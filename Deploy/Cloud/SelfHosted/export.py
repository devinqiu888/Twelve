"""Bundle the self-hosted Session, Transfer and console into a standalone Workers ZIP."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile, ZIP_DEFLATED
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument("output", type=Path)
output = parser.parse_args().output.resolve()
here = Path(__file__).resolve().parent
root = here.parents[2]
output.parent.mkdir(parents=True, exist_ok=True)
with TemporaryDirectory(dir=output.parent) as directory:
    staging = Path(directory)
    worker = staging / "worker.mjs"
    subprocess.run([str(root / "node_modules/.bin/esbuild"), "Backend/Cloud/SelfHosted/worker.js", "--bundle",
                    "--platform=browser", "--format=esm", "--outfile=" + str(worker)], cwd=root, check=True)
    archive = staging / "workers.zip"
    with ZipFile(archive, "w", compression=ZIP_DEFLATED) as package:
        for path, name in [(worker, "worker.mjs"), (here / "wrangler.example.toml", "wrangler.toml"),
                           (here / "README.md", "README.md"), (here / "console.sql", "console.sql"),
                           (root / "LICENSE", "LICENSE"),
                           (root / "Backend/Connection/vendor/LICENSE", "licenses/qrcode-generator.txt"),
                           (root / "node_modules/hono/LICENSE", "licenses/hono.txt"),
                           (root / "node_modules/jose/LICENSE.md", "licenses/jose.md"),
                           (here / "invite-uses.sql", "invite-uses.sql"),
                           (root / "Backend/Cloud/schema.sql", "albums.sql"),
                           (root / "Backend/Cloud/merge-album-settings.sql", "merge-album-settings.sql"),
                           (root / "Backend/Cloud/Statistics/schema.sql", "statistics.sql")]:
            package.write(path, "Twelve-Workers/" + name)
    with ZipFile(archive) as package:
        if package.testzip():
            raise RuntimeError("Archive verification failed")
    archive.replace(output)
print(output)
