#!/usr/bin/env python3
"""Enforce the package rules in docs/03-High-Level-Design.md section 3.4.

Checks, for every package in Packages/ and every app in Apps/:
  * local package dependencies declared in Package.swift are allowed;
  * remote dependencies are on the third-party allowlist, for this package,
    and pinned with `exact:`;
  * every `import` in Sources/ is allowed (Package.swift can't show framework
    imports such as AppKit, so source files are read too);
  * shared packages never import SwiftUI, AppKit, UIKit or IOKit;
  * Agent* and Companion* code never import each other;
  * feature packages never depend on AgentServer;
  * every package on disk has a rule, and every rule has a package.

Usage: scripts/check-dependencies.py [repo-root]
Exit code 0 when clean, 1 when a rule is broken.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parent.parent)
RULES = json.loads((ROOT / "scripts" / "dependency-rules.json").read_text())

IMPORT_RE = re.compile(
    r"^\s*(?:@[\w()]+\s+)*import\s+"
    r"(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?"
    r"([A-Za-z_]\w*)",
    re.MULTILINE,
)
LOCAL_DEP_RE = re.compile(r'\.package\(\s*path:\s*"\.\./([^"/]+)"')
REMOTE_DEP_RE = re.compile(r'\.package\(\s*url:\s*"([^"]+)"\s*,\s*([a-zA-Z]+):')

errors: list[str] = []


def err(where: str, message: str) -> None:
    errors.append(f"{where}: {message}")


def strip_comments(text: str) -> str:
    """Remove // and /* */ comments, leaving string literals (and URLs in them) intact."""
    out = []
    i, n = 0, len(text)
    in_string = False
    while i < n:
        c = text[i]
        if in_string:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if c == '"':
                in_string = False
            i += 1
        elif c == '"':
            in_string = True
            out.append(c)
            i += 1
        elif text.startswith("//", i):
            end = text.find("\n", i)
            i = n if end == -1 else end
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            i = n if end == -1 else end + 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def family(name: str) -> str:
    if name.startswith("Agent"):
        return "agent"
    if name.startswith("Companion"):
        return "companion"
    return "shared"


def imports_in(directory: pathlib.Path) -> list[tuple[pathlib.Path, str]]:
    found = []
    for path in sorted(directory.rglob("*.swift")):
        for module in IMPORT_RE.findall(strip_comments(path.read_text())):
            found.append((path, module))
    return found


def check_imports(where_kind: str, own: str | None, allowed_packages: list[str],
                  extra: list[str], third_party_modules: list[str],
                  sources: pathlib.Path) -> None:
    allowed = set(RULES["baselineImports"]) | set(allowed_packages) | set(extra) | set(third_party_modules)
    if own:
        allowed.add(own)
    for path, module in imports_in(sources):
        rel = path.relative_to(ROOT)
        if where_kind == "shared" and module in RULES["forbiddenInShared"]:
            err(str(rel), f"shared code must not import {module}")
            continue
        if where_kind == "agent" and family(module) == "companion" or \
           where_kind == "companion" and family(module) == "agent":
            err(str(rel), f"{where_kind} code must not import {module}")
            continue
        if module not in allowed:
            err(str(rel), f"import {module} is not allowed here (see dependency-rules.json)")


def third_party_modules_for(package: str) -> list[str]:
    modules = []
    for spec in RULES["thirdParty"].values():
        if package in spec["allowedIn"]:
            modules += spec["modules"]
    return modules


def check_package(name: str, rule: dict) -> None:
    pkg_dir = ROOT / "Packages" / name
    manifest_path = pkg_dir / "Package.swift"
    if not manifest_path.exists():
        err(f"Packages/{name}", "rule exists but Package.swift is missing")
        return
    manifest = strip_comments(manifest_path.read_text())

    for dep in LOCAL_DEP_RE.findall(manifest):
        if dep == "BridgeTestSupport":   # test helpers; allowed for test targets of any package
            continue
        if dep not in rule["packages"]:
            err(f"Packages/{name}/Package.swift", f"depends on {dep}, which section 3.4 does not allow")
        if name in RULES["featurePackages"] and dep == "AgentServer":
            err(f"Packages/{name}/Package.swift", "feature packages must not depend on AgentServer (use AgentRuntime)")

    for url, requirement in REMOTE_DEP_RE.findall(manifest):
        spec = RULES["thirdParty"].get(url)
        if spec is None:
            err(f"Packages/{name}/Package.swift", f"third-party dependency {url} is not on the allowlist")
        elif name not in spec["allowedIn"]:
            err(f"Packages/{name}/Package.swift", f"{url} is not allowed in {name}")
        if requirement != "exact":
            err(f"Packages/{name}/Package.swift", f"{url} must be pinned with exact:, not {requirement}:")

    kind = "shared" if rule["kind"] in ("shared", "test") else rule["kind"]
    check_imports(kind, name, rule["packages"], rule["imports"],
                  third_party_modules_for(name), pkg_dir / "Sources")

    # Tests may import the package itself, its allowed dependencies and the test frameworks.
    tests = pkg_dir / "Tests"
    if tests.exists():
        check_imports(kind, name, rule["packages"] + ["BridgeTestSupport"],
                      rule["imports"] + RULES["testImports"],
                      third_party_modules_for(name), tests)


def main() -> int:
    on_disk = {p.parent.name for p in (ROOT / "Packages").glob("*/Package.swift")}
    ruled = set(RULES["packages"])
    for missing in sorted(on_disk - ruled):
        err(f"Packages/{missing}", "package has no entry in dependency-rules.json")

    for name, rule in sorted(RULES["packages"].items()):
        check_package(name, rule)

    for app, rule in sorted(RULES["apps"].items()):
        sources = ROOT / app
        if not sources.exists():
            err(app, "app folder missing")
            continue
        check_imports(rule["kind"], None, rule["packages"], rule["imports"], [], sources)

    if errors:
        print(f"Dependency check FAILED ({len(errors)} problem(s)):")
        for line in errors:
            print(f"  - {line}")
        return 1
    print(f"Dependency check passed: {len(ruled)} packages, {len(RULES['apps'])} apps.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
