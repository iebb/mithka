"""What a store run of release.yml leaves behind, read from the workflow itself.

Tests of the recovery scripts build their evidence here. Renaming a job, step or
artifact in the workflow fails them until the scripts know the new name.
"""

from pathlib import Path
import re

WORKFLOWS = Path(__file__).resolve().parents[2] / ".github/workflows"
RELEASE = (WORKFLOWS / "release.yml").read_text()
QUALITY = (WORKFLOWS / "quality.yml").read_text()


def _jobs(workflow):
    """Map each job ID to its text."""
    parts = re.split(r"(?m)^  ([a-z][a-z-]*):\n", workflow.split("\njobs:\n")[1])
    return dict(zip(parts[1::2], parts[2::2]))


def _name(job):
    return re.search(r"(?m)^    name: (.+)$", job)[1]


def _steps(job):
    """The named steps of a job, each as its text."""
    steps = re.split(r"(?m)^      - ", job.partition("\n    steps:\n")[2])[1:]
    return [step for step in steps if step.startswith("name: ")]


def _matrix(job_id, job):
    """The values each parallel copy of a job runs with."""
    if job_id == "build-desktop":
        # The prepare job writes this matrix with a small Python program.
        entries = re.findall(r"dict\((platform=.+)\)", _jobs(RELEASE)["prepare"])
        return [dict(re.findall(r"(\w+)='([^']*)'", entry)) for entry in entries]
    return [{"abi": abi} for abi in re.findall(r"(?m)^          - abi: (.+)$", job)] or [{}]


def _fill(text, values):
    text = re.sub(
        r"\$\{\{ (?:matrix|needs\.prepare\.outputs)\.(\w+) \}\}",
        lambda match: values[match[1]],
        text,
    )
    if "${{" in text:
        raise ValueError(f"unknown expression in release.yml: {text}")
    return text


def _runs(step, values):
    match = re.search(r"(?m)^        if: matrix\.platform (==|!=) '(\w+)'$", step)
    return not match or (values["platform"] == match[2]) == (match[1] == "==")


def _uploads(version, date):
    outputs = {"release_date": date, "artifact_label": f"{version}-{date}"}
    for job_id, job in _jobs(RELEASE).items():
        if "actions/upload-artifact@" not in job:
            continue
        for matrix in _matrix(job_id, job):
            values = outputs | matrix
            for step in _steps(job):
                if "actions/upload-artifact@" in step and _runs(step, values):
                    yield step, values


def jobs(source):
    """Every job of a successful store run, as the Actions API lists them."""
    quality = _name(_jobs(RELEASE)["quality"])
    gate = re.search(r"format\('([^']+)'", _name(_jobs(QUALITY)["flutter"]))[1]
    skipped = _name(_jobs(QUALITY)["merge-identity"])
    result = [
        {"name": f"{quality} / {gate.format(source)}", "conclusion": "success"},
        # A skipped job keeps the expressions of its name.
        {"name": f"{quality} / {skipped}", "conclusion": "skipped"},
    ]
    for job_id, job in _jobs(RELEASE).items():
        if job_id == "quality":
            continue
        for values in _matrix(job_id, job):
            steps = [
                {"name": step[6 : step.index("\n")], "conclusion": "success"}
                for step in _steps(job)
            ]
            result.append(
                {
                    "name": _fill(_name(job), values),
                    "conclusion": "success",
                    "steps": steps,
                }
            )
    return result


def artifacts(version, date):
    """Every artifact of a store run, the Windows debug symbols included."""
    return [
        {
            "name": _fill(re.search(r"(?m)^          name: (.+)$", step)[1], values),
            "expired": False,
        }
        for step, values in _uploads(version, date)
    ]


def packages(version, date):
    """The file names inside those artifacts, without the debug symbols."""
    return [
        _fill(name, values)
        for step, values in _uploads(version, date)
        for name in re.findall(r"(?m)^ {10,}(?:path: )?dist/(mithka-.+)$", step)
    ]


def finish_step():
    """The job and step that finalize the release, found by what they run."""
    [found] = [
        (_name(job), step[6 : step.index("\n")])
        for job in _jobs(RELEASE).values()
        for step in _steps(job)
        if 'github_packages.py" finish ' in step
    ]
    return found
