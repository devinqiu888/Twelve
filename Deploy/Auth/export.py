"""Export Docker, Cloudflare, or both self-contained authentication deployments."""
from argparse import ArgumentParser
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile

parser = ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path)
parser.add_argument("--target", choices=["docker", "cloudflare", "both"], default="both")
args = parser.parse_args()
target = args.output.resolve()
deploy = Path(__file__).resolve().parent
album = deploy.parents[1]
source = album / "Backend/Auth"


def export_service(archive, service, prefix):
    folder = deploy / service
    archive.write(album / "Docs/Auth" / (service + ".md"), prefix + "README.md")
    archive.write(source / ".gitignore", prefix + ".gitignore")
    if (source / "LICENSE").is_file():
        archive.write(source / "LICENSE", prefix + "LICENSE")
    files = ["shared/accounts.mjs", "shared/grants.mjs", "shared/schema.sql"]

    if service == "Docker":
        files += ["docker/accounts.mjs", "docker/database.mjs", "docker/server.mjs", "tests/docker-auth.test.mjs"]
        archive.write(folder / "Dockerfile", prefix + "Dockerfile")
        archive.write(folder / "Dockerfile.dockerignore", prefix + ".dockerignore")
        compose = (folder / "compose.yaml").read_text().replace(
            "context: ../../../Backend/Auth", "context: ."
        ).replace("dockerfile: ../../Deploy/Auth/Docker/Dockerfile", "dockerfile: Dockerfile")
        archive.writestr(prefix + "compose.yaml", compose)
    else:
        files += ["cloudflare/create-account.mjs", "cloudflare/worker.mjs"]
        config = (folder / "wrangler.example.toml").read_text().replace(
            "../../../Backend/Auth/cloudflare/worker.mjs", "cloudflare/worker.mjs"
        )
        archive.writestr(prefix + "wrangler.example.toml", config)
    for name in files:
        archive.write(source / name, prefix + name)


target.parent.mkdir(parents=True, exist_ok=True)
with TemporaryDirectory(dir=target.parent) as folder:
    stage = Path(folder) / "auth.zip"
    with ZipFile(stage, "w", compression=ZIP_DEFLATED) as archive:
        if args.target == "both":
            for service in ("Docker", "Cloudflare"):
                export_service(archive, service, f"Twelve-Auth/{service}/")
        else:
            service = {"docker": "Docker", "cloudflare": "Cloudflare"}[args.target]
            export_service(archive, service, f"Twelve-Auth-{service}/")
    with ZipFile(stage) as archive:
        if archive.testzip() is not None:
            raise RuntimeError("Could not verify authentication package")
    stage.replace(target)
print(target)
