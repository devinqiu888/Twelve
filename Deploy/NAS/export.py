"""Package the NAS service with only the modules shared with the Workers."""
import argparse
import shutil
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile, ZIP_DEFLATED

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path)
args = parser.parse_args()
deploy = Path(__file__).resolve().parent
root = deploy.parents[1]
source_dir = "Backend/NAS"
# Keep paths used by existing unpacked installations and their Compose configurations.
package_dir = "FriendAlbum/NAS"
output = args.output.resolve()
output.parent.mkdir(parents=True, exist_ok=True)
prefix = "Twelve-NAS/"
ignore = (deploy / "Dockerfile.dockerignore").read_text()

with TemporaryDirectory(dir=output.parent) as folder:
    staging = Path(folder) / "nas.zip"
    deps = Path(folder) / "runtime"
    deps.mkdir()
    for name in ("package.json", "package-lock.json"):
        shutil.copy2(root / source_dir / name, deps / name)
    subprocess.run(["npm", "ci", "--omit=dev", "--ignore-scripts", "--no-audit", "--no-fund"],
                   cwd=deps, check=True)
    with ZipFile(staging, "w", compression=ZIP_DEFLATED) as archive:
        for path in sorted((deps / "node_modules").rglob("*")):
            if path.is_symlink() or path.suffix == ".node":
                raise RuntimeError("Review platform-specific runtime dependency before packaging")
            if path.is_file():
                archive.write(path, prefix + package_dir + "/" + path.relative_to(deps).as_posix())
        for rule in ignore.splitlines():
            if not rule.startswith("!"):
                continue
            for path in sorted(root.glob(rule[1:])):
                if not path.is_file():
                    continue
                packaged = path.relative_to(root / "Backend")
                archive.write(path, prefix + "FriendAlbum/" + packaged.as_posix())
        for name in [".env.example", ".gitignore", "compose.public-https.yaml"]:
            archive.write(deploy / name, prefix + name)
        archive.write(root / "Docs/NAS.md", prefix + "README.md")
        archive.write(root / "LICENSE", prefix + "LICENSE")
        dockerfile = (deploy / "Dockerfile").read_text().replace("Backend/", "FriendAlbum/")
        dockerfile = dockerfile.replace("RUN npm ci --prefix FriendAlbum/NAS --omit=dev --ignore-scripts --no-audit --no-fund",
                                        """RUN node --input-type=module -e "await import('./FriendAlbum/NAS/console-auth.mjs')" """.rstrip())
        archive.writestr(prefix + "Dockerfile", dockerfile)
        context = ignore.replace("Backend", "FriendAlbum")
        context += "\n!FriendAlbum/NAS/node_modules\n!FriendAlbum/NAS/node_modules/**\n"
        archive.writestr(prefix + "Dockerfile.dockerignore", context)
        compose = (deploy / "compose.yaml").read_text().replace("context: ../..", "context: .").replace(
            "dockerfile: Deploy/NAS/Dockerfile", "dockerfile: Dockerfile"
        )
        archive.writestr(prefix + "compose.yaml", compose)
        for path in sorted((root / source_dir / "tests").glob("*.mjs")):
            archive.write(path, prefix + package_dir + "/tests/" + path.name)
    with ZipFile(staging) as archive:
        if archive.testzip() is not None:
            raise RuntimeError("Archive verification failed")
    staging.replace(output)
print(output)
