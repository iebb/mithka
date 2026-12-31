import importlib.util
import argparse
import copy
import io
import json
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.append(str(Path(__file__).parent))
import store_release_evidence as STORE_RUN

SOURCE = Path(__file__).resolve().parents[2] / "scripts/weekly_store_release.py"
SPEC = importlib.util.spec_from_file_location("weekly_store_release", SOURCE)
RELEASE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RELEASE)


class WeeklyReleaseTest(unittest.TestCase):
    def test_only_an_optional_harmonyos_failure_skips_publication_recovery(self):
        def jobs(ohos, publish):
            listed = {job["name"]: job for job in STORE_RUN.jobs("a" * 40)}
            listed["Build HarmonyOS hap"]["conclusion"] = ohos
            listed["Publish GitHub Release"]["conclusion"] = publish
            return {"jobs": list(listed.values())}

        cases = {
            ("failure", "success"): True,
            ("success", "success"): False,
            ("failure", "failure"): False,
            ("failure", "skipped"): False,
        }
        for (ohos, publish), expected in cases.items():
            with (
                self.subTest(ohos=ohos, publish=publish),
                patch.object(RELEASE, "api", return_value=jobs(ohos, publish)),
            ):
                self.assertEqual(RELEASE.optional_package_failure_only(9), expected)
        required_failed = jobs("failure", "success")
        for job in required_failed["jobs"]:
            if job["name"] == "Build arm64-v8a APK":
                job["conclusion"] = "failure"
        with patch.object(RELEASE, "api", return_value=required_failed):
            self.assertFalse(RELEASE.optional_package_failure_only(9))

    def test_package_retry_records_only_one_successor_on_current_master(self):
        plan = {"source_sha": "a" * 40, "version": "1.16.11"}
        controller = "b" * 40
        with (
            patch.dict(os.environ, {"GITHUB_SHA": controller}),
            patch.object(RELEASE, "command", return_value="") as git,
            patch.object(RELEASE, "api", return_value={"object": {"sha": controller}}),
            patch.object(RELEASE, "github_release", return_value=None) as release,
            patch.object(RELEASE, "record_marker") as marker,
        ):
            with self.assertRaisesRegex(RELEASE.Error, "no existing"):
                RELEASE.package_intent(plan, allow_create=False)
            release.return_value = {"id": 1}
            with self.assertRaisesRegex(RELEASE.Error, "already exists"):
                RELEASE.package_intent(plan, failed_build=9)
            marker.assert_not_called()
            release.return_value = None
            data, new = RELEASE.package_intent(plan, failed_build=9)
            git.assert_called_with(
                RELEASE.sys.executable, "scripts/github_packages.py", "open",
                "v1.16.11", plan["source_sha"],
            )
            self.assertTrue(new)
            self.assertEqual(data["failed_build"], 9)
            self.assertEqual(data["workflow_sha"], controller)
            self.assertEqual(
                marker.call_args.args[:2],
                ("github-package-build-v1.16.11-retry-9", plan["source_sha"]),
            )
            git.return_value = json.dumps(data)
            self.assertEqual(
                RELEASE.package_intent(plan, failed_build=9), (data, False)
            )
            with self.assertRaisesRegex(RELEASE.Error, "another source"):
                RELEASE.package_intent(plan, failed_build=10)
            marker.assert_called_once()

    def test_package_only_recovery_never_submits_or_advances_the_stores(self):
        plan = {"version": "1.16.11", "source_sha": "a" * 40}
        result = {
            "apple_platforms_verified": ["IOS", "MAC_OS"],
            "apple_platforms_deferred": [],
        }
        with (
            patch.dict(os.environ, {"GITHUB_EVENT_NAME": "workflow_dispatch"}),
            patch.object(RELEASE, "assert_context"),
            patch.object(
                RELEASE.argparse.ArgumentParser,
                "parse_args",
                return_value=argparse.Namespace(
                    operation="packages", release_key="2026-12-20"
                ),
            ),
            patch.object(RELEASE, "prepare", return_value=plan) as prepare,
            patch.object(RELEASE, "submitted_snapshot", return_value=result) as verify,
            patch.object(RELEASE, "submit") as submit,
            patch.object(RELEASE, "advance_development_version") as advance,
            patch.object(RELEASE, "api") as api,
            patch.object(RELEASE, "publish_github_release") as publish,
            patch.object(RELEASE, "request_appgallery_submission") as gallery,
            patch.object(RELEASE, "record_completion") as complete,
        ):
            self.assertEqual(RELEASE.main(), 0)
            prepare.assert_called_once_with(
                "2026-12-20", None, None, existing_only=True
            )
            verify.assert_called_once_with(plan)
            publish.assert_called_once_with(plan, retry_build=True)
            gallery.assert_called_once_with(plan)
            complete.assert_called_once_with(plan, result)
            submit.assert_not_called()
            advance.assert_not_called()
            api.assert_not_called()

    def test_package_only_rechecks_play_and_both_exact_apple_builds(self):
        plan = dict(
            version="1.16.11",
            source_sha="a" * 40,
            apple_build_number="2298",
            android_version_code=123,
        )
        builds = [
            dict(
                id=p,
                platform=p,
                marketing_version="1.16.11",
                version="2298",
                processingState="VALID",
                expired=False,
                buildAudienceType="APP_STORE_ELIGIBLE",
            )
            for p in RELEASE.APPLE_WORKFLOWS
        ]
        versions = [
            dict(platform=p, build_id=p, version="1.16.11", state="WAITING_FOR_REVIEW")
            for p in RELEASE.APPLE_WORKFLOWS
        ]
        with (
            patch.object(RELEASE, "command", return_value="version: 1.17.0+315"),
            patch.object(RELEASE, "play_state") as play,
            patch.object(
                RELEASE,
                "asc_state",
                return_value=dict(builds=builds, versions=versions),
            ),
        ):
            result = RELEASE.submitted_snapshot(plan)
            self.assertEqual(result["apple_platforms_verified"], ["IOS", "MAC_OS"])
            play.assert_called_once_with(123)
            versions[0]["build_id"] = "another build"
            with self.assertRaisesRegex(RELEASE.Error, "did not match"):
                RELEASE.submitted_snapshot(plan)

    def test_build_retry_requires_verified_source_and_skipped_publication(self):
        source = "a" * 40
        controller = "b" * 40
        run = dict(
            id=9,
            repository={"full_name": RELEASE.REPO},
            path=".github/workflows/release.yml",
            head_branch="master",
            event="workflow_dispatch",
            head_sha=controller,
            status="completed",
            conclusion="failure",
        )
        jobs = STORE_RUN.jobs(source)
        listed = {job["name"]: job for job in jobs}
        quality = f"Required quality gate / Analyze and test release source {source}"
        listed["Build Linux x64"]["conclusion"] = "failure"
        listed["Publish GitHub Release"]["conclusion"] = "skipped"

        def eligible():
            return RELEASE.failed_native_build({"source_sha": source}, run, controller)

        with patch.object(
            RELEASE, "api", return_value=dict(jobs=jobs, total_count=len(jobs))
        ):
            self.assertTrue(eligible())
            listed["Publish GitHub Release"]["conclusion"] = "failure"
            self.assertFalse(eligible())
            listed[quality]["conclusion"] = "failure"
            with self.assertRaisesRegex(RELEASE.Error, "pinned source"):
                eligible()
            run["head_sha"] = "c" * 40
            with self.assertRaisesRegex(RELEASE.Error, "identity"):
                eligible()

    def test_build_retry_reuses_the_same_source_and_refuses_unknown_dispatch(self):
        plan = {"source_sha": "a" * 40, "version": "1.16.11"}
        initial = {
            "workflow_sha": "b" * 40,
            "started_after": "2026-12-20T00:00:00+00:00",
        }
        retry = dict(initial, workflow_sha="c" * 40)
        failed = dict(
            id=9,
            status="completed",
            conclusion="failure",
            created_at="2026-12-20T00:01:00Z",
        )
        for new in (True, False):
            with (
                self.subTest(new=new),
                patch.dict(os.environ, {"GITHUB_SHA": retry["workflow_sha"]}),
                patch.object(RELEASE, "command", return_value=plan["source_sha"]),
                patch.object(
                    RELEASE,
                    "package_intent",
                    side_effect=[(initial, False), (retry, new)],
                ) as markers,
                patch.object(RELEASE, "runs", side_effect=[[failed], []]),
                patch.object(
                    RELEASE,
                    "api",
                    side_effect=[failed, {"object": {"sha": retry["workflow_sha"]}}],
                ),
                patch.object(RELEASE, "wait_run", side_effect=RELEASE.Error("failed")),
                patch.object(
                    RELEASE, "optional_package_failure_only", return_value=False
                ),
                patch.object(RELEASE, "failed_native_build", return_value=True),
                patch.object(RELEASE, "github_release", return_value=None),
                patch.object(
                    RELEASE, "dispatch", side_effect=RELEASE.Error("dispatched")
                ) as dispatch,
                self.assertRaisesRegex(
                    RELEASE.Error, "dispatched" if new else "unknown"
                ),
            ):
                RELEASE.publish_github_release(plan, retry_build=True)
            markers.assert_called_with(plan, failed_build=9)
            if new:
                dispatch.assert_called_once_with(
                    "release.yml",
                    "master",
                    retry["workflow_sha"],
                    {"source_commit": plan["source_sha"], "desktop_test_only": "false"},
                )
            else:
                dispatch.assert_not_called()

    def test_package_recovery_reuses_its_recorded_dispatch_and_never_rebuilds(self):
        plan = {"version": "1.8.8", "source_sha": "a" * 40}
        original = {"id": 9}
        intent = {
            "workflow_sha": "c" * 40,
            "started_after": "2026-10-27T00:00:00+00:00",
        }
        recovery = {"id": 11, "created_at": "2026-10-27T00:00:01Z"}
        with (
            patch.object(RELEASE, "command") as command,
            patch.object(RELEASE, "package_intent", return_value=(intent, False)),
            patch.object(RELEASE, "runs", return_value=[recovery]),
            patch.object(
                RELEASE,
                "api",
                return_value={"status": "completed", "conclusion": "success"},
            ),
            patch.object(RELEASE, "dispatch") as dispatch,
            patch.object(RELEASE, "wait_run") as wait,
        ):
            self.assertEqual(
                RELEASE.recover_github_publication(plan, original, "b" * 40), recovery
            )
            self.assertIn("--verify", command.call_args.args)
            dispatch.assert_not_called()
            wait.assert_called_once_with(recovery, "c" * 40, "github-store-publish.yml")

    def test_failed_publication_can_resume_only_after_a_real_publisher_correction(self):
        plan = {"version": "1.8.8", "source_sha": "a" * 40}
        old_intent = {
            "workflow_sha": "c" * 40,
            "started_after": "2026-10-27T00:00:00+00:00",
        }
        new_intent = dict(old_intent, workflow_sha="d" * 40)
        old = {"id": 11, "created_at": "2026-10-27T00:00:01Z"}
        failed = {
            "status": "completed",
            "conclusion": "failure",
            "head_sha": "c" * 40,
            "path": ".github/workflows/github-store-publish.yml",
            "event": "workflow_dispatch",
        }
        head = {"object": {"sha": "d" * 40}}
        for changed in (False, True):
            with (
                patch.object(
                    RELEASE,
                    "command",
                    return_value="scripts/publish_store_github_release.py"
                    if changed
                    else "",
                ),
                patch.object(
                    RELEASE,
                    "package_intent",
                    side_effect=[(old_intent, False), (new_intent, True)],
                ) as intents,
                patch.object(RELEASE, "runs", side_effect=[[old], []]),
                patch.object(RELEASE, "api", side_effect=[failed, head, head]),
                patch.object(RELEASE, "dispatch", return_value={"id": 12}) as dispatch,
                patch.object(
                    RELEASE,
                    "wait_run",
                    side_effect=None
                    if changed
                    else RELEASE.Error("old attempt failed"),
                ),
            ):
                if changed:
                    self.assertEqual(
                        RELEASE.recover_github_publication(plan, {"id": 9}, "b" * 40),
                        {"id": 12},
                    )
                    self.assertEqual(
                        intents.call_args.kwargs["retry_controller"], "d" * 40
                    )
                    self.assertEqual(
                        dispatch.call_args.args[0], "github-store-publish.yml"
                    )
                else:
                    with self.assertRaises(RELEASE.Error):
                        RELEASE.recover_github_publication(plan, {"id": 9}, "b" * 40)
                    self.assertEqual(intents.call_count, 1)
                    dispatch.assert_not_called()

    def test_unknown_recovery_is_not_redispatched_and_failed_builds_cannot_reserve_it(
        self,
    ):
        plan = {"version": "1.8.8", "source_sha": "a" * 40}
        intent = {
            "workflow_sha": "c" * 40,
            "started_after": "2026-10-27T00:00:00+00:00",
        }
        with (
            patch.object(RELEASE, "command"),
            patch.object(RELEASE, "package_intent", return_value=(intent, False)),
            patch.object(RELEASE, "runs", return_value=[]),
            patch.object(RELEASE, "dispatch") as dispatch,
            self.assertRaises(RELEASE.Error),
        ):
            RELEASE.recover_github_publication(plan, {"id": 9}, "b" * 40)
        dispatch.assert_not_called()
        with (
            patch.object(
                RELEASE, "command", side_effect=RELEASE.Error("build evidence failed")
            ),
            patch.object(RELEASE, "package_intent") as marker,
            self.assertRaises(RELEASE.Error),
        ):
            RELEASE.recover_github_publication(plan, {"id": 9}, "b" * 40)
        marker.assert_not_called()

    def test_completion_waits_for_stores_development_bump_and_same_version_github_packages(
        self,
    ):
        plan = {"version": "1.8.8", "source_sha": "a" * 40}
        for deferred in ([], ["MAC_OS"]):
            events = []
            result = {
                "apple_platforms_verified": ["IOS"] if deferred else ["IOS", "MAC_OS"],
                "apple_platforms_deferred": deferred,
            }
            with (
                self.subTest(deferred=deferred),
                tempfile.TemporaryDirectory() as directory,
                patch.dict(os.environ, {"GITHUB_STEP_SUMMARY": directory + "/summary"}),
                patch.object(
                    RELEASE.argparse.ArgumentParser,
                    "parse_args",
                    return_value=argparse.Namespace(
                        operation="release", release_key="2026-10-27"
                    ),
                ),
                patch.object(RELEASE, "assert_context"),
                patch.object(RELEASE, "play_state", return_value={}),
                patch.object(RELEASE, "asc_state", return_value={}),
                patch.object(RELEASE, "prepare", return_value=plan),
                patch.object(
                    RELEASE, "start_github_packages",
                    side_effect=lambda _plan: events.append("open"),
                ),
                patch.object(RELEASE, "request_appgallery_submission", return_value=True),
                patch.object(
                    RELEASE, "submit",
                    side_effect=lambda _plan: events.append("stores") or result,
                ),
                patch.object(
                    RELEASE, "advance_development_version",
                    side_effect=lambda _plan: events.append("development"),
                ),
                patch.object(RELEASE, "api") as api,
                patch.object(
                    RELEASE, "publish_github_release",
                    side_effect=lambda _plan: events.append("github"),
                ),
                patch.object(
                    RELEASE, "record_completion",
                    side_effect=lambda _plan, _result: events.append("complete"),
                ) as complete,
            ):
                self.assertEqual(RELEASE.main(), 0)
                complete.assert_called_once_with(plan, result)
                self.assertEqual(
                    events, ["open", "stores", "development", "github", "complete"]
                )
                # A store release must leave the next minor for the scheduled nightly.
                api.assert_not_called()
                summary = Path(directory, "summary").read_text()
                self.assertIn("Play production verified", summary)
                if deferred:
                    self.assertIn("Apple submitted: IOS.", summary)
                    self.assertIn("macOS deferred", summary)
                    self.assertIn("Release remains unfinished", summary)
                else:
                    self.assertIn("Apple submitted: IOS, MAC_OS.", summary)
                    self.assertNotIn("deferred", summary)

    def test_post_bump_quality_is_requested_only_when_missing(self):
        with patch.object(
            RELEASE, "api", side_effect=[{"workflow_runs": []}, None]
        ) as api:
            RELEASE.ensure_master_quality("a" * 40)
            self.assertEqual(api.call_count, 2)
            self.assertEqual(api.call_args.args[1], {"ref": "master", "inputs": {}})
        with patch.object(
            RELEASE, "api", return_value={"workflow_runs": [{"id": 1}]}
        ) as api:
            RELEASE.ensure_master_quality("a" * 40)
            self.assertEqual(api.call_count, 1)

    def test_appgallery_is_requested_only_for_a_release_with_a_harmonyos_hap(self):
        plan = {"version": "1.13.1"}
        hap = {"assets": [{"name": "mithka-1.13.1-20261201-ohos-arm64.hap"}]}
        with patch.object(RELEASE, "github_release", return_value=hap), patch.object(
            RELEASE, "api"
        ) as api, patch("sys.stdout", io.StringIO()):
            self.assertTrue(RELEASE.request_appgallery_submission(plan))
        api.assert_called_once_with(
            "actions/workflows/appgallery-submit.yml/dispatches",
            {"ref": "master", "inputs": {"version": "1.13.1", "operation": "submit"}},
        )
        no_hap = {"assets": [{"name": "mithka-1.13.1-20261201-android-arm64-v8a.apk"}]}
        for release in (no_hap, None):
            with patch.object(RELEASE, "github_release", return_value=release), patch.object(
                RELEASE, "api"
            ) as api, patch("sys.stdout", io.StringIO()):
                self.assertFalse(RELEASE.request_appgallery_submission(plan))
            api.assert_not_called()

    def test_failed_base_quality_cannot_reserve_another_store_snapshot(self):
        with patch.object(
            RELEASE,
            "api",
            return_value={
                "workflow_runs": [
                    {"id": 1, "status": "completed", "conclusion": "failure"}
                ]
            },
        ):
            with self.assertRaises(RELEASE.Error):
                RELEASE.validate_release_base("a" * 40)

    def test_github_packages_require_the_store_source_version_and_server_digests(self):
        plan = {"source_sha": "a" * 40, "version": "1.8.8", "android_version_code": 500}
        suffixes = [
            "android-arm64-v8a.apk",
            "android-armeabi-v7a.apk",
            "windows-x64.zip",
            "windows-arm64.zip",
            "windows-x64-setup.exe",
            "windows-arm64-setup.exe",
            "macos-arm64.zip",
            "macos-x64.zip",
            "linux-x64.tar.gz",
            "linux-arm64.tar.gz",
            "linux-x64.AppImage",
            "linux-arm64.AppImage",
            "linux-x64.AppImage.zsync",
            "linux-arm64.AppImage.zsync",
        ]
        files = {
            f"mithka-1.8.8-20261027-{suffix}": {"sha256": "c" * 64, "size": 100}
            for suffix in suffixes
        }
        manifest = dict(plan, files=files)
        release = {
            "tag_name": "v1.8.8",
            "draft": False,
            "prerelease": False,
            "assets": [
                {
                    "name": name,
                    "digest": "sha256:" + value["sha256"],
                    "size": value["size"],
                }
                for name, value in files.items()
            ],
        }
        RELEASE.verify_github_packages(release, manifest, plan)
        partial = dict(manifest, files=dict(list(files.items())[:-1]))
        with self.assertRaisesRegex(RELEASE.Error, "missing AppImage"):
            RELEASE.verify_github_packages(
                dict(release, assets=release["assets"][:-1]), partial, plan
            )
        release["assets"][0]["digest"] = "sha256:" + "d" * 64
        with self.assertRaises(RELEASE.Error):
            RELEASE.verify_github_packages(release, manifest, plan)
        release["assets"][0]["digest"] = "sha256:" + "c" * 64
        hap = {
            "mithka-1.8.8-20261027-ohos-arm64.hap": {"sha256": "c" * 64, "size": 1}
        }
        with_hap = dict(manifest, files={**files, **hap})
        hap_release = dict(
            release,
            assets=release["assets"]
            + [{"name": next(iter(hap)), "digest": "sha256:" + "c" * 64, "size": 1}],
        )
        RELEASE.verify_github_packages(hap_release, with_hap, plan)
        duplicate = dict(
            manifest,
            files={
                **with_hap["files"],
                "mithka-1.8.8-20261028-ohos-arm64.hap": {"sha256": "c" * 64, "size": 1},
            },
        )
        with self.assertRaises(RELEASE.Error):
            RELEASE.verify_github_packages(hap_release, duplicate, plan)
        for changed in [
            dict(manifest, version="1.8.0"),
            dict(manifest, source_sha="b" * 40),
            dict(manifest, files={}),
        ]:
            with self.assertRaises(RELEASE.Error):
                RELEASE.verify_github_packages(release, changed, plan)
        release["draft"] = True
        with self.assertRaises(RELEASE.Error):
            RELEASE.verify_github_packages(release, manifest, plan)

    def test_github_packages_accept_the_pre_split_universal_macos_archive(self):
        plan = {"source_sha": "a" * 40, "version": "1.10.3", "android_version_code": 5}
        common = [
            "android-arm64-v8a.apk",
            "android-armeabi-v7a.apk",
            "windows-x64.zip",
            "windows-arm64.zip",
            "windows-x64-setup.exe",
            "windows-arm64-setup.exe",
            "linux-x64.tar.gz",
            "linux-arm64.tar.gz",
            "linux-x64.AppImage",
            "linux-arm64.AppImage",
        ]

        def verify(macos):
            files = {
                f"mithka-1.10.3-20261103-{suffix}": {"sha256": "c" * 64, "size": 1}
                for suffix in common + macos
            }
            release = {
                "tag_name": "v1.10.3",
                "draft": False,
                "prerelease": False,
                "assets": [
                    {"name": name, "digest": "sha256:" + "c" * 64, "size": 1}
                    for name in files
                ],
            }
            RELEASE.verify_github_packages(release, dict(plan, files=files), plan)

        verify(["macos-universal.zip"])
        verify(["macos-arm64.zip", "macos-x64.zip"])
        verify(["macos-arm64.zip", "macos-x64.zip", "macos-arm64.xml", "macos-x64.xml"])
        for incomplete in (
            ["macos-arm64.zip", "macos-x64.zip", "macos-arm64.xml"],
            [],
            ["macos-arm64.zip"],
            ["macos-universal.zip", "macos-arm64.zip"],
        ):
            with self.assertRaises(RELEASE.Error):
                verify(incomplete)

    def test_development_advances_one_minor_from_the_submitted_version_only(self):
        self.assertEqual(RELEASE.development_target("1.8.8", "1.8.8"), "1.9.0")
        self.assertEqual(RELEASE.development_target("1.9.11", "1.9.11"), "1.10.0")
        self.assertIsNone(RELEASE.development_target("1.9.0", "1.8.8"))
        self.assertIsNone(RELEASE.development_target("1.9.2", "1.8.8"))
        with self.assertRaises(RELEASE.Error):
            RELEASE.development_target("1.8.9", "1.8.8")

    def test_state_lookup_failure_reports_only_sanitized_class_and_status(self):
        result = subprocess.CompletedProcess(
            [],
            1,
            "",
            "private-key-or-response\nStore state lookup failed (MithkaAppStoreRelease::ApiError, HTTP 503)\nother-private-value",
        )
        with patch.object(RELEASE.subprocess, "run", return_value=result):
            with self.assertRaises(RELEASE.Error) as raised:
                RELEASE.command("ruby", "scripts/store_release_state.rb")
        self.assertEqual(
            str(raised.exception),
            "Store state lookup failed (MithkaAppStoreRelease::ApiError, HTTP 503)",
        )

    def test_a_later_run_resumes_unfinished_snapshots_before_allocating(self):
        tags = ["store-2026-10-27", "store-v1.8.8"]
        self.assertEqual(RELEASE.release_key(None, tags, "2026-10-30"), "2026-10-27")
        with self.assertRaises(RELEASE.Error):
            RELEASE.release_key("2026-10-30", tags, "2026-10-30")
        tags.append("store-complete-2026-10-27")
        self.assertEqual(RELEASE.release_key(None, tags, "2026-10-30"), "2026-10-30")
        tags.extend(["store-2026-10-29", "store-2026-10-30"])
        with self.assertRaises(RELEASE.Error):
            RELEASE.release_key(None, tags, "2026-11-06")

    def test_normal_patch_is_preserved_or_advanced_above_used_versions(self):
        self.assertEqual(RELEASE.choose_version("1.8.6", ["1.7.11", "1.8.5"]), "1.8.6")
        self.assertEqual(RELEASE.choose_version("1.8.6", ["1.8.7", "1.8.4"]), "1.8.8")
        self.assertEqual(RELEASE.choose_version("1.8.0", []), "1.8.1")
        self.assertEqual(RELEASE.choose_version("1.8.11", ["1.8.9"]), "1.8.11")

    def test_new_major_or_minor_and_abnormal_versions_require_attention(self):
        for used in [["1.9.0"], ["2.0.1"], ["1.8"], ["1.8.01"]]:
            with self.subTest(used=used), self.assertRaises(RELEASE.Error):
                RELEASE.choose_version("1.8.6", used)

    def test_android_code_exceeds_live_and_nightly_even_if_clock_lags(self):
        self.assertEqual(RELEASE.next_android_code([100, 300, 200], 250), 301)
        self.assertEqual(RELEASE.next_android_code([100], 350), 350)
        with self.assertRaises(RELEASE.Error):
            RELEASE.next_android_code([2100000000], 100)

    def test_provider_and_branch_context_cannot_be_overridden(self):
        good = {
            "GITHUB_REPOSITORY": "iebb/mithka",
            "GITHUB_REF": "refs/heads/master",
            "GITHUB_EVENT_NAME": "schedule",
        }
        RELEASE.assert_context(good)
        for key, value in [
            ("GITHUB_REPOSITORY", "attacker/mithka"),
            ("GITHUB_REF", "refs/heads/nightly"),
            ("GITHUB_EVENT_NAME", "pull_request"),
        ]:
            with self.assertRaises(RELEASE.Error):
                RELEASE.assert_context(dict(good, **{key: value}))

    def test_failed_or_changed_native_run_is_never_treated_as_success(self):
        run = {"id": 10}
        state = {
            "head_sha": "a" * 40,
            "path": ".github/workflows/ios-testflight.yml",
            "event": "workflow_dispatch",
            "status": "completed",
            "conclusion": "failure",
        }
        with (
            patch.object(RELEASE, "api", return_value=state),
            self.assertRaises(RELEASE.Error),
        ):
            RELEASE.wait_run(run, "a" * 40, "ios-testflight.yml")
        state["conclusion"] = "success"
        with (
            patch.object(RELEASE, "api", return_value=state),
            self.assertRaises(RELEASE.Error),
        ):
            RELEASE.wait_run(run, "b" * 40, "ios-testflight.yml")

    def play_run_and_jobs(self):
        run = {
            "id": 99,
            "head_sha": "a" * 40,
            "path": ".github/workflows/google-play.yml",
            "event": "workflow_dispatch",
            "status": "completed",
            "conclusion": "failure",
        }
        jobs = [
            {"name": name, "conclusion": "success"}
            for name in [
                "Verify source snapshot",
                "Required quality gate / Analyze and test",
                "Read release version",
                "Publish AAB to Google Play",
            ]
        ]
        jobs.append(
            {"name": "Record published Play version code", "conclusion": "failure"}
        )
        return run, jobs

    def test_only_a_failed_marker_can_be_reconciled_without_another_upload(self):
        run, jobs = self.play_run_and_jobs()

        def api(path):
            return {"jobs": jobs} if "/jobs?" in path else run

        with patch.object(RELEASE, "api", side_effect=api):
            self.assertEqual(
                RELEASE.wait_run(
                    {"id": 99},
                    "a" * 40,
                    "google-play.yml",
                    allow_play_marker_failure=True,
                ),
                run,
            )
            with self.assertRaises(RELEASE.Error):
                RELEASE.wait_run({"id": 99}, "a" * 40, "google-play.yml")
            # Actual upload or Quality failures are never treated as a marker
            # issue, even when the marker job failed too.
            for index in [1, 3]:
                jobs[index]["conclusion"] = "failure"
                with self.assertRaises(RELEASE.Error):
                    RELEASE.wait_run(
                        {"id": 99},
                        "a" * 40,
                        "google-play.yml",
                        allow_play_marker_failure=True,
                    )
                jobs[index]["conclusion"] = "success"
            run["head_sha"] = "b" * 40
            with self.assertRaises(RELEASE.Error):
                RELEASE.verify_play_publication(99, "a" * 40)

    def test_existing_upload_attempt_is_resumed_without_redispatch(self):
        with (
            patch.object(RELEASE, "runs", return_value=[{"id": 10}]),
            patch.object(RELEASE, "dispatch") as dispatch,
        ):
            self.assertEqual(
                RELEASE.build_run("ios-testflight.yml", {"source_sha": "a" * 40}),
                {"id": 10},
            )
            dispatch.assert_not_called()

    def test_ambiguous_upload_attempts_block(self):
        with (
            patch.object(RELEASE, "runs", return_value=[{"id": 10}, {"id": 11}]),
            patch.object(RELEASE, "dispatch") as dispatch,
        ):
            with self.assertRaises(RELEASE.Error):
                RELEASE.build_run("ios-testflight.yml", {"source_sha": "a" * 40})
            dispatch.assert_not_called()

    def test_exact_builds_require_both_platforms_and_app_store_eligibility(self):
        plan = {"version": "1.8.8", "apple_build_number": "1698"}
        builds = [
            {
                "id": platform,
                "platform": platform,
                "marketing_version": "1.8.8",
                "version": "1698",
                "processingState": "VALID",
                "expired": False,
                "buildAudienceType": "APP_STORE_ELIGIBLE",
            }
            for platform in ["IOS", "MAC_OS"]
        ]
        self.assertEqual(
            set(RELEASE.exact_builds({"builds": builds}, plan)), {"IOS", "MAC_OS"}
        )
        self.assertIsNone(RELEASE.exact_builds({"builds": builds[:1]}, plan))
        builds[1]["buildAudienceType"] = "INTERNAL_ONLY"
        with self.assertRaises(RELEASE.Error):
            RELEASE.exact_builds({"builds": builds}, plan)

    def test_store_submission_validates_both_apple_plans_before_play_and_verifies_poststate(
        self,
    ):
        plan = {
            "version": "1.8.8",
            "apple_build_number": "1698",
            "source_sha": "a" * 40,
            "tag": "store-v1.8.8",
            "android_version_code": 500,
            "notes_path": "distribution/app-store/release-notes-1.8.8.json",
        }
        state = {
            "versions": [],
            "builds": [
                {
                    "id": platform,
                    "platform": platform,
                    "marketing_version": "1.8.8",
                    "version": "1698",
                    "processingState": "VALID",
                    "expired": False,
                    "buildAudienceType": "APP_STORE_ELIGIBLE",
                }
                for platform in ["IOS", "MAC_OS"]
            ],
        }
        events = []

        def dispatch(workflow, ref, sha, inputs):
            events.append((workflow, inputs.get("operation"), inputs.get("platform")))
            if workflow == "app-store-submit.yml" and inputs["operation"] == "submit":
                state["versions"].append(
                    {
                        "platform": inputs["platform"],
                        "version": "1.8.8",
                        "build_id": inputs["uploaded_build_id"],
                        "state": "WAITING_FOR_REVIEW",
                    }
                )
            return {"id": len(events)}

        with (
            patch.object(RELEASE, "build_run", return_value={"id": 10}),
            patch.object(RELEASE, "wait_run"),
            patch.object(RELEASE, "asc_state", return_value=state),
            patch.object(RELEASE, "api", return_value={"object": {"sha": "b" * 40}}),
            patch.object(RELEASE, "runs", return_value=[]),
            patch.object(RELEASE, "dispatch", side_effect=dispatch),
            patch.object(RELEASE, "play_state") as play,
            patch.object(RELEASE, "record_play_marker") as marker,
        ):
            RELEASE.submit(plan)
            play.assert_called_once_with(500)
            marker.assert_called_once_with("a" * 40, 500, 3)
        self.assertEqual(
            events,
            [
                ("app-store-submit.yml", "validate", "IOS"),
                ("app-store-submit.yml", "validate", "MAC_OS"),
                ("google-play.yml", None, None),
                ("app-store-submit.yml", "submit", "IOS"),
                ("app-store-submit.yml", "submit", "MAC_OS"),
            ],
        )

    def test_existing_failed_play_run_is_not_redispatched_or_followed_by_asc_submission(
        self,
    ):
        plan = {
            "version": "1.8.8",
            "apple_build_number": "1698",
            "source_sha": "a" * 40,
            "tag": "store-v1.8.8",
            "android_version_code": 500,
            "notes_path": "distribution/app-store/release-notes-1.8.8.json",
        }
        builds = {platform: {"id": platform} for platform in ["IOS", "MAC_OS"]}

        def wait(run, *_args, **_kwargs):
            if run["id"] == 99:
                raise RELEASE.Error("failed publication")

        with (
            patch.object(RELEASE, "build_run", return_value={"id": 10}),
            patch.object(RELEASE, "wait_run", side_effect=wait),
            patch.object(RELEASE, "asc_state", return_value={"versions": []}),
            patch.object(RELEASE, "exact_builds", return_value=builds),
            patch.object(RELEASE, "api", return_value={"object": {"sha": "b" * 40}}),
            patch.object(RELEASE, "runs", return_value=[{"id": 99}]),
            patch.object(RELEASE, "dispatch", return_value={"id": 20}) as dispatch,
        ):
            with self.assertRaises(RELEASE.Error):
                RELEASE.submit(plan)
            self.assertEqual(dispatch.call_count, 2)
            self.assertTrue(
                all(
                    call.args[0] == "app-store-submit.yml"
                    and call.args[3]["operation"] == "validate"
                    for call in dispatch.call_args_list
                )
            )

    def test_deferral_is_only_for_a_planned_mac_slot_held_by_another_version(self):
        plan = {"version": "1.9.6", "deferred_apple_platforms": ["MAC_OS"]}
        for state in RELEASE.SUBMITTED:
            with self.subTest(state=state):
                versions = [
                    {"platform": "MAC_OS", "version": "1.9.5", "state": state}
                ]
                expected = ["MAC_OS"] if state in RELEASE.ACTIVE_APPLE_STATES else []
                self.assertEqual(
                    RELEASE.deferred_platforms(plan, {"versions": versions}), expected
                )
        for versions in (
            [],
            [{"platform": "MAC_OS", "version": "1.9.6", "state": "IN_REVIEW"}],
            [{"platform": "MAC_OS", "version": "1.9.5", "state": "REJECTED"}],
            [{"platform": "IOS", "version": "1.9.5", "state": "IN_REVIEW"}],
        ):
            self.assertEqual(
                RELEASE.deferred_platforms(plan, {"versions": versions}), []
            )
        for invalid in (
            ["IOS"], ["MAC_OS", "IOS"], ["MAC_OS", "MAC_OS"], "MAC_OS", None
        ):
            with self.subTest(invalid=invalid), self.assertRaises(RELEASE.Error):
                RELEASE.validate_plan(
                    dict(plan, deferred_apple_platforms=invalid), "2026-10-30"
                )

    def test_deferred_mac_resumes_without_duplicate_uploads(self):
        plan = {
            "version": "1.9.6",
            "apple_build_number": "1698",
            "source_sha": "a" * 40,
            "tag": "store-v1.9.6",
            "android_version_code": 500,
            "notes_path": "distribution/app-store/release-notes-1.9.6.json",
            "deferred_apple_platforms": ["MAC_OS"],
        }
        review = {
            "id": "mac-review",
            "platform": "MAC_OS",
            "version": "1.9.5",
            "build_id": "old-mac",
            "state": "IN_REVIEW",
        }
        original = copy.deepcopy(review)
        state = {"versions": [review], "builds": []}
        events = []
        attempts = {}

        def runs(workflow, _sha):
            return [attempts[workflow]] if workflow in attempts else []

        def dispatch(workflow, _ref, _sha, inputs):
            events.append((workflow, inputs.get("operation"), inputs.get("platform")))
            run = {"id": len(events)}
            if workflow in RELEASE.APPLE_WORKFLOWS.values():
                self.assertNotIn(workflow, attempts, "native upload repeated")
                self.assertEqual(inputs, {
                    "expected_source_commit": plan["source_sha"],
                    "distribute_testflight": "false",
                })
                platform = next(
                    p for p, w in RELEASE.APPLE_WORKFLOWS.items() if w == workflow
                )
                state["builds"].append({
                    "id": platform,
                    "platform": platform,
                    "marketing_version": plan["version"],
                    "version": "1698",
                    "processingState": "VALID",
                    "expired": False,
                    "buildAudienceType": "APP_STORE_ELIGIBLE",
                })
                attempts[workflow] = run
            elif workflow == "google-play.yml":
                self.assertNotIn(workflow, attempts, "Play upload repeated")
                attempts[workflow] = run
            elif inputs["operation"] == "submit":
                state["versions"].append({
                    "platform": inputs["platform"],
                    "version": plan["version"],
                    "build_id": inputs["uploaded_build_id"],
                    "state": "WAITING_FOR_REVIEW",
                })
            return run

        with (
            patch.object(RELEASE, "wait_run"),
            patch.object(RELEASE, "asc_state", return_value=state),
            patch.object(RELEASE, "api", return_value={"object": {"sha": "b" * 40}}),
            patch.object(RELEASE, "runs", side_effect=runs),
            patch.object(RELEASE, "dispatch", side_effect=dispatch),
            patch.object(RELEASE, "play_state"),
            patch.object(RELEASE, "record_play_marker"),
            patch("sys.stdout", new_callable=io.StringIO) as output,
        ):
            partial = RELEASE.submit(plan)
            self.assertEqual(partial, {
                "apple_platforms_verified": ["IOS"],
                "apple_platforms_deferred": ["MAC_OS"],
            })
            self.assertIn("macOS deferred", output.getvalue())
            self.assertEqual(events, [
                ("ios-testflight.yml", None, None),
                ("macos-testflight.yml", None, None),
                ("app-store-submit.yml", "validate", "IOS"),
                ("google-play.yml", None, None),
                ("app-store-submit.yml", "submit", "IOS"),
            ])
            self.assertEqual(review, original)
            events.clear()
            # Still blocked: retry reuses iOS/Play and touches neither listing.
            self.assertEqual(RELEASE.submit(plan), partial)
            self.assertEqual(events, [])
            self.assertEqual(review, original)
            # Deferral never waives either build's eligibility or the iOS
            # submitted-build identity. Both uploads still pass the normal gate.
            for build in state["builds"]:
                build["expired"] = True
                with self.subTest(platform=build["platform"]):
                    with self.assertRaises(RELEASE.Error):
                        RELEASE.submit(plan)
                build["expired"] = False
            state["versions"][1]["build_id"] = "different-ios-build"
            with self.assertRaises(RELEASE.Error):
                RELEASE.submit(plan)
            state["versions"][1]["build_id"] = "IOS"
            self.assertEqual(events, [])
            # Apple clears the old review externally. Only macOS is newly
            # submitted; all pinned uploads and iOS/Play publications are reused.
            review["state"] = "READY_FOR_DISTRIBUTION"
            complete = RELEASE.submit(plan)
            self.assertEqual(complete, {
                "apple_platforms_verified": ["IOS", "MAC_OS"],
                "apple_platforms_deferred": [],
            })
            self.assertEqual(events, [
                ("app-store-submit.yml", "validate", "MAC_OS"),
                ("app-store-submit.yml", "submit", "MAC_OS"),
            ])
            self.assertEqual(review, dict(original, state="READY_FOR_DISTRIBUTION"))
            events.clear()
            self.assertEqual(RELEASE.submit(plan), complete)
            self.assertEqual(events, [])

    def test_completion_never_claims_deferred_mac_as_verified(self):
        plan = {
            "version": "1.9.6",
            "release_key": "2026-10-30",
            "source_sha": "a" * 40,
            "apple_build_number": "1698",
            "android_version_code": 500,
            "deferred_apple_platforms": ["MAC_OS"],
        }
        partial = {
            "apple_platforms_verified": ["IOS"],
            "apple_platforms_deferred": ["MAC_OS"],
        }
        with patch.object(RELEASE, "record_marker") as marker:
            RELEASE.record_completion(plan, partial)
            self.assertEqual(marker.call_args.args[0], "store-partial-2026-10-30")
            self.assertEqual(
                marker.call_args.args[2]["apple_platforms_verified"], ["IOS"]
            )
            RELEASE.record_completion(plan, {
                "apple_platforms_verified": ["IOS", "MAC_OS"],
                "apple_platforms_deferred": [],
            })
            self.assertEqual(marker.call_args.args[0], "store-complete-2026-10-30")
            marker.reset_mock()
            for verified, deferred in (
                (["MAC_OS"], ["IOS"]),
                (["IOS"], []),
                (["IOS", "MAC_OS"], ["MAC_OS"]),
            ):
                with (
                    self.subTest(verified=verified, deferred=deferred),
                    self.assertRaises(RELEASE.Error),
                ):
                    RELEASE.record_completion(plan, {
                        "apple_platforms_verified": verified,
                        "apple_platforms_deferred": deferred,
                    })
            with self.assertRaises(RELEASE.Error):
                RELEASE.record_completion(dict(plan, deferred_apple_platforms=[]), partial)
            marker.assert_not_called()

    def test_snapshot_publication_and_resume_use_real_git_and_immutable_tags(self):
        # Exercise the production allocator against a local bare remote. No
        # signing keys, provider credentials or real repository writes.
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            remote = root / "remote.git"
            repo = root / "repo"
            subprocess.run(
                ["git", "init", "--bare", "--initial-branch=master", str(remote)],
                check=True,
                capture_output=True,
            )
            subprocess.run(
                ["git", "clone", str(remote), str(repo)],
                check=True,
                capture_output=True,
            )
            previous = Path.cwd()
            os.chdir(repo)
            try:
                RELEASE.command("git", "config", "user.name", "Store test")
                RELEASE.command("git", "config", "user.email", "test@example.com")
                Path("pubspec.yaml").write_text(
                    "name: example\nversion: 1.8.6+295\n\ndependencies: {}\n"
                )
                Path("android").mkdir()
                Path("android/version-code.txt").write_text("100\n")
                Path("distribution/app-store").mkdir(parents=True)
                RELEASE.command("git", "add", ".")
                RELEASE.command("git", "commit", "-m", "Initial")
                RELEASE.command("git", "push", "origin", "master", "master:nightly")
                state = {
                    "versions": [{
                        "id": "existing-mac-review",
                        "platform": "MAC_OS",
                        "version": "1.8.5",
                        "state": "IN_REVIEW",
                        "build_id": "old-mac-build",
                    }],
                    "trains": [{"version": "1.8.7"}],
                }
                play = {"highest_version_code": 400}
                with patch.object(RELEASE.time, "time", return_value=200):
                    planned = RELEASE.prepare("2026-10-30", state, play)
                    self.assertEqual(planned["version"], "1.8.8")
                    self.assertEqual(planned["android_version_code"], 401)
                    self.assertEqual(planned["deferred_apple_platforms"], ["MAC_OS"])
                    # A HarmonyOS-only release can reserve a version before
                    # that version appears on TestFlight or nightly.
                    RELEASE.command("git", "tag", "store-v1.8.9")
                    self.assertEqual(RELEASE.prepare("2026-10-30", state, play)["version"], "1.8.10")
                    RELEASE.command("git", "tag", "-d", "store-v1.8.9")
                    RELEASE.command("git", "tag", "v1.8.10")
                    self.assertEqual(RELEASE.prepare("2026-10-30", state, play)["version"], "1.8.11")
                    RELEASE.command("git", "tag", "-d", "v1.8.10")
                    for platform in ("IOS", "TV_OS"):
                        with (
                            self.subTest(platform=platform),
                            self.assertRaises(RELEASE.Error),
                        ):
                            RELEASE.prepare(
                                "2026-10-30",
                                {
                                    "versions": [{"platform": platform, "state": "IN_REVIEW"}],
                                    "trains": [],
                                },
                                play,
                            )
                    self.assertEqual(
                        RELEASE.command("git", "status", "--porcelain"), ""
                    )

                    def reject_base(_commit):
                        raise RELEASE.Error("failed base")

                    with self.assertRaises(RELEASE.Error):
                        RELEASE.prepare(
                            "2026-10-30",
                            state,
                            play,
                            apply=True,
                            base_validator=reject_base,
                        )
                    self.assertEqual(
                        RELEASE.command("git", "status", "--porcelain"), ""
                    )
                    self.assertEqual(
                        RELEASE.command("git", "rev-list", "--count", "HEAD"), "1"
                    )
                    plan = RELEASE.prepare("2026-10-30", state, play, apply=True)
                self.assertEqual(plan["apple_build_number"], "2")
                self.assertEqual(plan["deferred_apple_platforms"], ["MAC_OS"])
                annotation = json.loads(RELEASE.command(
                    "git", "for-each-ref", "--format=%(contents)",
                    "refs/tags/store-2026-10-30",
                ))
                self.assertEqual(annotation["deferred_apple_platforms"], ["MAC_OS"])
                self.assertEqual(
                    RELEASE.command("git", "rev-parse", "v1.8.8^{commit}"),
                    plan["source_sha"],
                )
                self.assertEqual(
                    RELEASE.command(
                        "git", "ls-remote", "origin", "refs/heads/master"
                    ).split()[0],
                    plan["source_sha"],
                )
                self.assertIn("dependencies: {}", Path("pubspec.yaml").read_text())
                self.assertEqual(RELEASE.command("git", "status", "--porcelain"), "")
                # A retry must keep the same source/code despite a higher live
                # version or clock. It must not allocate a second release.
                resumed = RELEASE.prepare(
                    "2026-10-30",
                    {"versions": [], "trains": [{"version": "1.8.10"}]},
                    {"highest_version_code": 900},
                    apply=True,
                )
                self.assertEqual(resumed, plan)
                self.assertEqual(
                    RELEASE.command("git", "rev-list", "--count", "HEAD"), "2"
                )
                # A partial release has a durable report but stays pending.
                RELEASE.record_completion(plan, {
                    "apple_platforms_verified": ["IOS"],
                    "apple_platforms_deferred": ["MAC_OS"],
                })
                partial = json.loads(RELEASE.command(
                    "git", "for-each-ref", "--format=%(contents)",
                    "refs/tags/store-partial-2026-10-30",
                ))
                self.assertEqual(partial["kind"], "store_partial")
                self.assertEqual(partial["apple_platforms_verified"], ["IOS"])
                self.assertEqual(partial["apple_platforms_deferred"], ["MAC_OS"])
                self.assertEqual(RELEASE.release_key(
                    None,
                    RELEASE.command("git", "tag", "--list").splitlines(),
                    "2026-11-06",
                ), "2026-10-30")
                # The next date cannot conceal an unresolved publication.
                with self.assertRaises(RELEASE.Error):
                    RELEASE.prepare("2026-10-31", state, play, apply=True)
                Path("controller.txt").write_text("new controller commit\n")
                RELEASE.command("git", "add", "controller.txt")
                RELEASE.command("git", "commit", "-m", "Advance controller")
                RELEASE.command("git", "push", "origin", "master")
                RELEASE.record_completion(plan, {
                    "apple_platforms_verified": ["IOS", "MAC_OS"],
                    "apple_platforms_deferred": [],
                })
                self.assertEqual(
                    RELEASE.command(
                        "git",
                        "ls-remote",
                        "origin",
                        "refs/tags/store-complete-2026-10-30^{}",
                    ).split()[0],
                    RELEASE.command("git", "rev-parse", "HEAD"),
                )
                recorded = json.loads(
                    RELEASE.command(
                        "git",
                        "for-each-ref",
                        "--format=%(contents)",
                        "refs/tags/store-complete-2026-10-30",
                    )
                )
                self.assertEqual(recorded["source_sha"], plan["source_sha"])
                self.assertEqual(recorded["kind"], "store_complete")
                with patch.object(RELEASE.time, "time", return_value=200):
                    RELEASE.advance_development_version(
                        plan,
                        state_reader=lambda: {"highest_version_code": 1000},
                        quality_requester=lambda _sha: None,
                    )
                self.assertIn("version: 1.9.0+297", Path("pubspec.yaml").read_text())
                self.assertIn("dependencies: {}", Path("pubspec.yaml").read_text())
                self.assertEqual(Path("android/version-code.txt").read_text(), "1001\n")
                self.assertEqual(
                    RELEASE.command("git", "rev-parse", "store-v1.8.8^{commit}"),
                    plan["source_sha"],
                )
                self.assertEqual(
                    RELEASE.command(
                        "git", "ls-remote", "origin", "refs/heads/master"
                    ).split()[0],
                    RELEASE.command("git", "rev-parse", "HEAD"),
                )
                with patch.object(RELEASE, "play_state") as provider:
                    RELEASE.advance_development_version(
                        plan, state_reader=provider, quality_requester=lambda _sha: None
                    )
                    provider.assert_not_called()
                # Resume is idempotent and refuses another source identity.
                RELEASE.record_completion(plan, {
                    "apple_platforms_verified": ["IOS", "MAC_OS"],
                    "apple_platforms_deferred": [],
                })
                with self.assertRaises(RELEASE.Error):
                    RELEASE.record_marker(
                        "store-complete-2026-10-30",
                        "b" * 40,
                        {"kind": "store_complete"},
                    )
                with self.assertRaises(RELEASE.Error):
                    RELEASE.prepare(
                        "2026-10-31",
                        {"versions": [{"state": "WAITING_FOR_REVIEW"}], "trains": []},
                        play,
                        apply=True,
                    )
            finally:
                os.chdir(previous)

    def test_store_monday_and_nightly_tuesday_through_sunday(self):
        workflows = SOURCE.parents[1] / ".github/workflows"
        for name, schedule in (
            ("weekly-store-release.yml", "0 0 * * 1"),
            ("sync-nightly.yml", "0 0 * * 0,2-6"),
        ):
            with self.subTest(name=name):
                text = (workflows / name).read_text()
                self.assertEqual(
                    re.findall(r"^    - cron: '([^']+)'$", text, re.M), [schedule]
                )

    def test_every_allocator_lock_member_queues_instead_of_cancelling(self):
        workflows = SOURCE.parents[1] / ".github/workflows"
        members = {}
        for path in sorted(workflows.glob("*.yml")):
            text = path.read_text()
            block = re.search(
                r"^concurrency:\n((?:  .*\n|\s*\n)+)", text, re.M
            )
            if block and re.search(r"^\s+group: sync-nightly\s*$", block[1], re.M):
                members[path.name] = block[1]
        self.assertEqual(
            set(members), {"sync-nightly.yml", "weekly-store-release.yml"}
        )
        for name, block in members.items():
            with self.subTest(name):
                self.assertRegex(block, r"(?m)^\s+cancel-in-progress: false\s*$")
                self.assertRegex(block, r"(?m)^\s+queue: max\s*$")


if __name__ == "__main__":
    unittest.main()
