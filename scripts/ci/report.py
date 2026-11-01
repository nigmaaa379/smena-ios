#!/usr/bin/env python3
"""Собирает отчёт CI: ошибки сборки и тестов, скриншоты UI-тестов из .xcresult.
Результат — папка build/publish (её workflow публикует в ветку ci-screenshots)."""
import json
import os
import pathlib
import re
import shutil
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[2]
BUILD = ROOT / "build"
PUBLISH = BUILD / "publish"
RESULT = BUILD / "UITests.xcresult"
PREFIX = str(ROOT) + "/"

shutil.rmtree(PUBLISH, ignore_errors=True)
(PUBLISH / "shots").mkdir(parents=True)
(PUBLISH / "report").mkdir()


def read(path: pathlib.Path) -> list[str]:
    return path.read_text(errors="replace").replace(PREFIX, "").splitlines() if path.exists() else []


def write(name: str, lines: list[str]) -> None:
    (PUBLISH / "report" / name).write_text("\n".join(lines) + "\n")


swift = read(BUILD / "report" / "swift-test.log")
write("swift-test.txt", [l for l in swift if re.search(r"✘|error:|recorded an issue|Expectation failed|Test run with", l)][:300])

log = read(BUILD / "xcodebuild.log")
pattern = re.compile(r"(error:|\*\* (BUILD|TEST)|Test Case .* (failed|passed)|XCTAssert|Testing failed|failed \(|Failing tests|Executed \d+ test)")
errors, seen = [], set()
for index, line in enumerate(log):
    if pattern.search(line) and line not in seen:
        seen.add(line)
        errors.append(line)
        if "error:" in line:  # строка кода и маркер ^ после ошибки компилятора
            errors.extend(log[index + 1:index + 3])
write("xcodebuild-errors.txt", errors[:600])
write("xcodebuild-tail.txt", log[-120:])
write("bootstrap.txt", read(BUILD / "report" / "bootstrap.log")[-80:])

shots = []
if RESULT.exists():
    attachments = BUILD / "attachments"
    shutil.rmtree(attachments, ignore_errors=True)
    subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(RESULT),
                    "--output-path", str(attachments)], check=False)
    manifest = attachments / "manifest.json"
    if manifest.exists():
        for test in json.loads(manifest.read_text()):
            for item in test.get("attachments", []):
                source = attachments / item["exportedFileName"]
                name = re.sub(r"[^\w.-]+", "_", item.get("suggestedHumanReadableName") or source.name)
                name = re.sub(r"_\d+_[0-9A-F-]{36}", "", name)  # без UUID — имена стабильны между запусками
                if not source.exists():
                    continue
                if name.endswith(".png"):
                    shutil.copy(source, PUBLISH / "shots" / name)
                    shots.append(name)
                elif "UI_hierarchy" in name:  # дерево экрана в момент падения теста — для разбора
                    shutil.copy(source, PUBLISH / "report" / (name.removesuffix(".app") + ".txt"))
    for command, name in ((["summary"], "tests-summary.json"), (["tests"], "tests.json")):
        output = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", *command, "--path", str(RESULT)],
                                capture_output=True, text=True, check=False)
        (PUBLISH / "report" / name).write_text(output.stdout or output.stderr)

sha = os.environ.get("GITHUB_SHA", "local")[:7]
summary = [f"# CI {sha}", "", "## Ошибки", "", "```", *errors[:80], "```", "", "## Скриншоты", ""]
summary += [f"![{name}](shots/{name})" for name in sorted(shots)]
(PUBLISH / "README.md").write_text("\n".join(summary) + "\n")

step_summary = os.environ.get("GITHUB_STEP_SUMMARY")
if step_summary:
    with open(step_summary, "a") as handle:
        handle.write("\n".join(summary[:90]) + f"\n\nСкриншотов: {len(shots)}\n")
print(f"errors: {len(errors)} lines, screenshots: {len(shots)}")
