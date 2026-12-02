#!/usr/bin/env python3
"""Updates the public downloads repository (a checkout of Earl-Cran/twinkle-releases).

    update_page.py RELEASES_DIR REPO [--publish VERSION ZIP]

With --publish, adds the zip to downloads/ and writes latest.json, with the notes from
WHATSNEW.md. Either way, copies install.sh across and rewrites README.md from
distribution/README.md for the version in latest.json. Run from the top of the code repository.
"""
import json
import pathlib
import shutil
import sys


def notes_from_whatsnew(path: pathlib.Path) -> list[str]:
    if not path.exists():
        return []
    notes = []
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith(("- ", "* ")):
            notes.append(line[2:].strip())
    return notes


def main() -> None:
    args = sys.argv[1:]
    if len(args) < 2:
        sys.exit(__doc__)
    releases, repo = pathlib.Path(args[0]), args[1]
    manifest_path = releases / "latest.json"

    if "--publish" in args:
        i = args.index("--publish")
        version, zip_path = args[i + 1], pathlib.Path(args[i + 2])
        downloads = releases / "downloads"
        downloads.mkdir(exist_ok=True)
        shutil.copy2(zip_path, downloads / f"Twinkle-{version}.zip")
        manifest = {
            "version": version,
            "url": f"https://raw.githubusercontent.com/{repo}/main/downloads/Twinkle-{version}.zip",
            "notes": notes_from_whatsnew(pathlib.Path("WHATSNEW.md")),
        }
        manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    if not manifest_path.exists():
        print("No version published yet, so the download page is left as it is.")
        return
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))

    shutil.copy2("install.sh", releases / "install.sh")
    (releases / "install.sh").chmod(0o755)

    notes = manifest.get("notes") or []
    page = pathlib.Path("distribution/README.md").read_text(encoding="utf-8")
    page = (page.replace("{{VERSION}}", manifest["version"])
                .replace("{{REPO}}", repo)
                .replace("{{NOTES}}", "\n".join(f"- {n}" for n in notes) or "Small improvements."))
    (releases / "README.md").write_text(page, encoding="utf-8")


if __name__ == "__main__":
    main()
