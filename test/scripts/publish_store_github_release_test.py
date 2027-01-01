import copy
from fnmatch import fnmatch
import hashlib
import json
from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path += [str(ROOT / "scripts"), str(ROOT / "test/scripts")]
import github_packages
import publish_store_github_release as PUBLISHER
import store_release_evidence as STORE_RUN

SOURCE = "a" * 40
CONTROLLER = "b" * 40
DATE = "20261027"
PLAN = {
    "version": "1.8.8",
    "source_sha": SOURCE,
    "android_version_code": 1000,
    "date": DATE,
    "harmonyos": True,
}
NOTICE = github_packages.pending(SOURCE)
RELEASE_JOB, FINISH_STEP = STORE_RUN.finish_step()
OHOS_BUILD, OHOS_ATTACH = "Build HarmonyOS hap", "Attach verified HarmonyOS package"


def fail(jobs, name, *steps):
    """Fail these steps of one job, which skips the steps after them."""
    changed = copy.deepcopy(jobs)
    [job] = [job for job in changed if job["name"] == name]
    job["conclusion"] = "failure"
    names = [step["name"] for step in job.get("steps", [])]
    for index, step in enumerate(job.get("steps", [])):
        if step["name"] in steps:
            step["conclusion"] = "failure"
        elif steps and index > min(names.index(failed) for failed in steps):
            step["conclusion"] = "skipped"
    return changed


def conclude(jobs, **conclusions):
    names = {"build": OHOS_BUILD, "attach": OHOS_ATTACH, "release": RELEASE_JOB}
    changed = copy.deepcopy(jobs)
    for key, conclusion in conclusions.items():
        [job] = [job for job in changed if job["name"] == names[key]]
        job["conclusion"] = conclusion
    return changed


def evidence():
    """A store run of the current workflow that failed only in its final step."""
    run = {
        "id": 9,
        "repository": {"full_name": "iebb/mithka"},
        "path": ".github/workflows/release.yml",
        "event": "workflow_dispatch",
        "head_sha": CONTROLLER,
        "status": "completed",
        "conclusion": "failure",
    }
    jobs = fail(STORE_RUN.jobs(SOURCE), RELEASE_JOB, FINISH_STEP)
    return run, jobs, STORE_RUN.artifacts("1.8.8", DATE)


def verify(run, jobs, artifacts):
    return PUBLISHER.verify_build(run, jobs, artifacts, SOURCE, CONTROLLER, "1.8.8")


def without_hap(artifacts):
    return [a for a in artifacts if not a["name"].startswith("hap-")]


class GitHub:
    """One release in memory, behind the calls the publisher makes."""

    def __init__(self, root, release=None, attached=()):
        self.root = root
        self.release = release
        self.mutations = []
        self.uploads = []
        self.content = {}
        for path in attached:
            self.attach(path)

    def attach(self, path):
        content = path.read_bytes()
        identity = 100 + len(self.release["assets"])
        self.content[identity] = content
        self.release["assets"].append(
            {
                "id": identity,
                "name": path.name,
                "size": len(content),
                "digest": "sha256:" + hashlib.sha256(content).hexdigest(),
            }
        )

    def api(self, path, payload=None, method=None):
        if payload is not None:
            self.mutations.append((path, copy.deepcopy(payload), method))
            if self.release is None:
                self.release = {"id": 7, "assets": []}
            self.release.update(payload)
        elif path != "releases/7":
            raise AssertionError(f"unexpected read: {path}")
        return copy.deepcopy(self.release)

    def command(self, *args, data=None):
        if args[:2] == ("git", "show"):
            return json.dumps({"en-US": "Release notes", "zh-Hans": "发布说明"})
        if args[:2] == ("git", "rev-parse"):
            return CONTROLLER
        if args[:3] == ("gh", "release", "upload") and "--clobber" not in args:
            self.uploads.append(Path(args[4]).name)
            self.attach(Path(args[4]))
            return ""
        raise AssertionError(f"unexpected mutation: {args}")

    def publish(self, plan=PLAN, publication_run_id=88):
        (self.root / "release-manifest.json").unlink(missing_ok=True)
        with (
            patch.object(PUBLISHER, "api", side_effect=self.api),
            patch.object(PUBLISHER, "command", side_effect=self.command),
            patch.object(PUBLISHER, "asset_content", side_effect=self.content.get),
            patch.object(PUBLISHER, "verify_source", return_value=PLAN) as tags,
            patch.object(
                PUBLISHER,
                "existing_release",
                side_effect=lambda _: copy.deepcopy(self.release),
            ),
        ):
            PUBLISHER.publish(plan, 9, self.root, publication_run_id)
        return tags.call_count


def opened(**changes):
    """The public release that the prepare job opens before the builds."""
    return {
        "id": 7,
        "tag_name": "v1.8.8",
        "name": "Mithka 1.8.8",
        "body": NOTICE.replace("\n", "\r\n"),
        "draft": False,
        "prerelease": False,
        "make_latest": "false",
        "assets": [],
    } | changes


class StorePublicationTest(unittest.TestCase):
    def test_published_only_tag_lookup_falls_back_to_unique_authenticated_draft(self):
        missing = PUBLISHER.subprocess.CompletedProcess([], 1, "", "HTTP 404")
        draft = {"id": 7, "tag_name": "v1.8.8", "draft": True}
        with (
            patch.object(PUBLISHER.subprocess, "run", return_value=missing),
            patch.object(PUBLISHER, "api", return_value=[draft]) as api,
        ):
            self.assertEqual(PUBLISHER.existing_release("v1.8.8"), draft)
            api.assert_called_once_with("releases?per_page=100&page=1")
        with (
            patch.object(PUBLISHER.subprocess, "run", return_value=missing),
            patch.object(PUBLISHER, "api", return_value=[draft, draft]),
            self.assertRaises(PUBLISHER.Error),
        ):
            PUBLISHER.existing_release("v1.8.8")

    def test_a_store_run_that_failed_only_in_its_final_step_is_recoverable(self):
        self.assertEqual(verify(*evidence()), {"date": DATE, "harmonyos": True})

    def test_any_other_failed_missing_or_repeated_job_stops_recovery(self):
        run, jobs, artifacts = evidence()
        for index, job in enumerate(jobs):
            with self.subTest(job=job["name"]):
                if job["name"] != RELEASE_JOB:
                    for conclusion in ("failure", "cancelled"):
                        changed = copy.deepcopy(jobs)
                        changed[index]["conclusion"] = conclusion
                        with self.assertRaises(PUBLISHER.Error):
                            verify(run, changed, artifacts)
                if "Merge snapshot" not in job["name"]:
                    for changed in (jobs[:index] + jobs[index + 1 :], jobs + [job]):
                        with self.assertRaises(PUBLISHER.Error):
                            verify(run, changed, artifacts)
        for conclusion in ("success", "skipped", "cancelled"):
            with self.assertRaises(PUBLISHER.Error):
                verify(run, conclude(jobs, release=conclusion), artifacts)
        unknown = {"name": "Upload somewhere else", "conclusion": "success"}
        with self.assertRaises(PUBLISHER.Error):
            verify(run, jobs + [unknown], artifacts)

    def test_any_other_failed_step_of_the_release_job_stops_recovery(self):
        run, _, artifacts = evidence()
        passed = STORE_RUN.jobs(SOURCE)
        [release] = [job for job in passed if job["name"] == RELEASE_JOB]
        others = [s["name"] for s in release["steps"] if s["name"] != FINISH_STEP]
        self.assertIn("Verify and list artifacts", others)
        for steps in [(), *[(other,) for other in others]]:
            with self.subTest(steps=steps), self.assertRaises(PUBLISHER.Error):
                verify(run, fail(passed, RELEASE_JOB, *steps), artifacts)
        for other in others:
            with self.subTest(also=other), self.assertRaises(PUBLISHER.Error):
                verify(run, fail(passed, RELEASE_JOB, other, FINISH_STEP), artifacts)

    def test_harmonyos_may_be_absent_but_never_half_published(self):
        run, jobs, artifacts = evidence()
        # GitHub skips the attach job when the optional build fails.
        absent = conclude(jobs, build="failure", attach="skipped")
        self.assertEqual(
            verify(run, absent, without_hap(artifacts)),
            {"date": DATE, "harmonyos": False},
        )
        for changed, files in [
            (absent, artifacts),
            (jobs, without_hap(artifacts)),
            (conclude(jobs, build="failure"), artifacts),
            (conclude(jobs, attach="failure"), artifacts),
            (conclude(jobs, attach="skipped"), artifacts),
            (conclude(jobs, attach="skipped"), without_hap(artifacts)),
        ]:
            with self.assertRaises(PUBLISHER.Error):
                verify(run, changed, files)

    def test_wrong_repository_event_controller_and_state_are_rejected(self):
        run, jobs, artifacts = evidence()
        for changed in [
            dict(run, event="pull_request"),
            dict(run, head_sha=SOURCE),
            dict(run, repository={"full_name": "fork/mithka"}),
            dict(run, status="in_progress"),
            dict(run, conclusion="cancelled"),
            dict(run, path=".github/workflows/quality.yml"),
        ]:
            with self.assertRaises(PUBLISHER.Error):
                verify(changed, jobs, artifacts)
        with self.assertRaises(PUBLISHER.Error):
            PUBLISHER.verify_build(
                run, jobs, artifacts, CONTROLLER, CONTROLLER, "1.8.8"
            )

    def test_incomplete_expired_duplicate_or_mixed_date_artifacts_stop_recovery(self):
        run, jobs, artifacts = evidence()
        symbols = [a for a in artifacts if a["name"].startswith("symbols-windows-")]
        packages = [a for a in artifacts if a not in symbols]
        self.assertEqual((len(symbols), len(packages)), (2, 13))
        expected = {"date": DATE, "harmonyos": True}
        # Debug symbols are optional and never stop a recovery.
        self.assertEqual(verify(run, jobs, packages), expected)
        expired = [dict(a, expired=True) for a in symbols]
        self.assertEqual(verify(run, jobs, packages + expired), expected)
        for index, artifact in enumerate(packages):
            others = packages[:index] + packages[index + 1 :]
            another_day = artifact["name"].replace(DATE, "20261028")
            for changed in [
                others,
                packages + [artifact],
                others + [dict(artifact, expired=True)],
                others + [dict(artifact, name=another_day)],
            ]:
                with self.subTest(artifact["name"]):
                    with self.assertRaises(PUBLISHER.Error):
                        verify(run, jobs, changed)
        with self.assertRaises(PUBLISHER.Error):
            verify(run, jobs, artifacts + [{"name": f"desktop-bsd-x64-{DATE}"}])

    def test_recovery_downloads_the_packages_without_the_debug_symbols(self):
        workflow = (ROOT / ".github/workflows/github-store-publish.yml").read_text()
        [skipped] = re.findall(r"(?m)^          pattern: '!(.+)'$", workflow)
        for artifact in STORE_RUN.artifacts("1.8.8", DATE):
            self.assertEqual(
                fnmatch(artifact["name"], skipped),
                artifact["name"].startswith("symbols-windows-"),
            )

    def test_source_requires_matching_existing_tags_and_a_nonzero_patch(self):
        def command(*args, data=None):
            if args[:2] == ("git", "show"):
                return (
                    "version: 1.8.8+296" if args[2].endswith("pubspec.yaml") else "1000"
                )
            if args[:2] == ("git", "rev-parse"):
                return SOURCE
            return ""

        with patch.object(PUBLISHER, "command", side_effect=command) as calls:
            self.assertEqual(
                PUBLISHER.verify_source(SOURCE, CONTROLLER)["version"], "1.8.8"
            )
            self.assertFalse(
                any(
                    "push" in call.args or "tag" in call.args
                    for call in calls.call_args_list
                )
            )

        def wrong_tag(*args, data=None):
            return (
                CONTROLLER
                if args[:2] == ("git", "rev-parse")
                else command(*args, data=data)
            )

        with (
            patch.object(PUBLISHER, "command", side_effect=wrong_tag),
            self.assertRaises(PUBLISHER.Error),
        ):
            PUBLISHER.verify_source(SOURCE, CONTROLLER)
        with (
            patch.object(PUBLISHER, "command", return_value="version: 1.9.0+297"),
            self.assertRaises(PUBLISHER.Error),
        ):
            PUBLISHER.verify_source(SOURCE, CONTROLLER)

    def test_canonical_context_is_required_and_a_schedule_cannot_publish(self):
        env = {
            "GITHUB_REPOSITORY": "iebb/mithka",
            "GITHUB_REF": "refs/heads/master",
            "GITHUB_EVENT_NAME": "workflow_dispatch",
        }
        with patch.dict(PUBLISHER.os.environ, env, clear=True):
            PUBLISHER.context(publishing=True)
        for changed in [
            dict(env, GITHUB_REPOSITORY="fork/mithka"),
            dict(env, GITHUB_REF="refs/pull/1/merge"),
            dict(env, GITHUB_EVENT_NAME="pull_request"),
            dict(env, GITHUB_EVENT_NAME="schedule"),
        ]:
            with (
                patch.dict(PUBLISHER.os.environ, changed, clear=True),
                self.assertRaises(PUBLISHER.Error),
            ):
                PUBLISHER.context(publishing=True)

    def packages(self, harmonyos=True):
        """The downloaded files of a store run."""
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        for name in STORE_RUN.packages("1.8.8", DATE):
            if harmonyos or not name.endswith(".hap"):
                (root / name).write_bytes(name.encode())
        return root, sorted(root.iterdir())

    def original_manifest(self, root, paths):
        """The manifest that release.yml itself writes before its final step."""
        path = root / "release-manifest.json"
        files = {
            p.name: {
                "sha256": hashlib.sha256(p.read_bytes()).hexdigest(),
                "size": p.stat().st_size,
            }
            for p in paths
        }
        manifest = {
            "schema_version": 1,
            "source_sha": SOURCE,
            "version": "1.8.8",
            "android_version_code": 1000,
            "workflow_run_id": "9",
            "files": files,
        }
        path.write_text(json.dumps(manifest, indent=2) + "\n")
        return path

    def assert_refused(self, github, reason, plan=PLAN):
        before = copy.deepcopy(github.release)
        with self.assertRaisesRegex(PUBLISHER.Error, reason):
            github.publish(plan)
        self.assertEqual((github.mutations, github.uploads), ([], []))
        self.assertEqual(github.release, before)

    def test_opened_release_with_every_file_only_gains_its_manifest_and_notes(self):
        root, paths = self.packages()
        body = NOTICE.replace("\n", "\r\n") + "\r\nOwner's edit"
        github = GitHub(root, opened(body=body), paths)
        self.assertEqual(github.publish(), 3)
        self.assertEqual(github.uploads, ["release-manifest.json"])
        # One change, so the public downloads never disappear into a draft.
        [(path, payload, method)] = github.mutations
        self.assertEqual((path, method), ("releases/7", "PATCH"))
        self.assertEqual(
            payload,
            {
                "target_commitish": "master",
                "name": "Mithka 1.8.8 · 20261027",
                "body": "Release notes\n\n发布说明\n\n"
                f"Source: `{SOURCE}`\nOwner's edit",
                "draft": False,
                "prerelease": False,
                "make_latest": "true",
            },
        )
        manifest = json.loads((root / "release-manifest.json").read_text())
        self.assertEqual(manifest["workflow_run_id"], "9")
        self.assertEqual(set(manifest["files"]), {path.name for path in paths})
        # A second recovery finds the finished release and changes nothing.
        github.mutations.clear()
        github.uploads.clear()
        github.publish(publication_run_id=99)
        self.assertEqual((github.mutations, github.uploads), ([], []))

    def test_opened_release_gains_only_the_files_it_lacks(self):
        # The HarmonyOS package and the signed macOS update feeds are optional.
        for harmonyos, feeds in [(True, True), (False, True), (True, False)]:
            root, paths = self.packages(harmonyos)
            if not feeds:
                for feed in root.glob("*.xml"):
                    feed.unlink()
                paths = sorted(root.iterdir())
            github = GitHub(root, opened(), paths[::2])
            github.publish(dict(PLAN, harmonyos=harmonyos))
            self.assertEqual(
                github.uploads,
                [path.name for path in paths[1::2]] + ["release-manifest.json"],
            )
            self.assertEqual(github.release["make_latest"], "true")
            self.assertEqual(len(github.release["assets"]), len(paths) + 1)

    def test_manifest_from_the_original_run_is_kept_byte_for_byte(self):
        root, paths = self.packages()
        manifest = self.original_manifest(root, paths)
        original = manifest.read_bytes()
        # The final step failed after its upload, or only its reply was lost.
        for body, changes in [(NOTICE, 1), ("Release notes", 0)]:
            manifest.write_bytes(original)
            github = GitHub(root, opened(body=body), [*paths, manifest])
            github.publish()
            self.assertEqual(github.uploads, [])
            self.assertEqual(len(github.mutations), changes)
            self.assertEqual(manifest.read_bytes(), original)
            self.assertNotIn("mithka-packages", github.release["body"])

    def test_release_that_differs_from_the_verified_run_is_never_changed(self):
        root, paths = self.packages()
        elsewhere = github_packages.pending(CONTROLLER)
        for release, finished, reason in [
            (opened(prerelease=True), True, "is a prerelease"),
            (opened(body="Notes"), False, "asset set is incomplete"),
            (opened(body=elsewhere), True, "opened for another source"),
        ]:
            with self.subTest(reason):
                github = GitHub(root, release, paths)
                if finished:
                    github.attach(self.original_manifest(root, paths))
                self.assert_refused(github, reason)
        for draft in (False, True):
            for field, value, reason in [
                ("digest", "sha256:" + "0" * 64, "asset differs"),
                ("digest", None, "asset differs"),
                ("size", 0, "asset differs"),
                ("name", "unrelated.zip", "duplicate or unrelated"),
                ("name", paths[1].name, "duplicate or unrelated"),
            ]:
                with self.subTest(draft=draft, field=field, value=value):
                    github = GitHub(root, opened(draft=draft), paths)
                    github.release["assets"][0][field] = value
                    self.assert_refused(github, reason)
        manifest = self.original_manifest(root, paths)
        another_run = json.loads(manifest.read_text()) | {"workflow_run_id": "8"}
        manifest.write_text(json.dumps(another_run))
        github = GitHub(root, opened(), [*paths, manifest])
        self.assert_refused(github, "existing manifest does not match")

    def test_deleted_release_is_rebuilt_as_a_draft_before_it_is_public(self):
        root, paths = self.packages()
        github = GitHub(root)
        self.assertEqual(github.publish(), 3)
        self.assertEqual(len(github.uploads), len(paths) + 1)
        self.assertEqual(
            [(path, payload["draft"]) for path, payload, _ in github.mutations],
            [("releases", True), ("releases/7", False)],
        )
        for _, payload, _ in github.mutations:
            self.assertEqual(payload["target_commitish"], "master")
        manifest = json.loads((root / "release-manifest.json").read_text())
        self.assertEqual(manifest["source_sha"], SOURCE)
        self.assertEqual(manifest["publication_workflow_run_id"], "88")
        # A retry keeps the first upload's bytes and provenance.
        github.mutations.clear()
        github.uploads.clear()
        github.publish(publication_run_id=99)
        self.assertEqual((github.mutations, github.uploads), ([], []))
        manifest = json.loads((root / "release-manifest.json").read_text())
        self.assertEqual(manifest["publication_workflow_run_id"], "88")

    def test_wrong_downloaded_files_are_rejected_before_any_mutation(self):
        def extra(root, paths):
            (root / "mithka.pdb").write_bytes(b"symbols")

        def missing(root, paths):
            paths[0].unlink()

        def empty(root, paths):
            paths[0].write_bytes(b"")

        def one_feed(root, paths):
            next(root.glob("*-macos-x64.xml")).unlink()

        unverified = "do not match the verified package set"
        for change in (extra, missing, empty, one_feed):
            with self.subTest(change.__name__):
                root, paths = self.packages()
                github = GitHub(root, opened(), paths)
                change(root, paths)
                reason = "empty package" if change is empty else unverified
                self.assert_refused(github, reason)
        for harmonyos in (True, False):
            root, _ = self.packages(harmonyos)
            plan = dict(PLAN, harmonyos=not harmonyos)
            self.assert_refused(GitHub(root, opened()), unverified, plan)


if __name__ == "__main__":
    unittest.main()
