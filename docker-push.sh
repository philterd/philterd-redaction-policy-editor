#!/usr/bin/env bash
#
# Push the Philterd Redaction Policy Editor Docker image to its registry (DockerHub by default).
#
# Pushes both philterd/philterd-redaction-policy-editor:<version> and :latest. The version is taken
# from the Maven project version unless overridden via the VERSION environment variable or the first
# argument. Make sure you have run ./docker-build.sh and `docker login` first.
#
# Usage:
#   ./docker-push.sh             # version from pom.xml
#   ./docker-push.sh 1.2.0       # explicit version
#   VERSION=1.2.0 ./docker-push.sh
#
# Requires trivy (https://trivy.dev), which scans the images first. It stops if one has a HIGH or
# CRITICAL vulnerability with a fix available, or if the version is already published with another
# image. Set SKIP_SCAN=1 to push without the scan, or OVERWRITE=1 to replace a published version.
#
set -euo pipefail

IMAGE="${IMAGE:-philterd/philterd-redaction-policy-editor}"

# Run from the repository root (where this script lives) regardless of the invocation directory.
# trivy reads .trivyignore from here.
cd "$(dirname "$0")"

VERSION="${1:-${VERSION:-$(mvn help:evaluate -Dexpression=project.version -q -DforceStdout)}}"

if [[ -z "${VERSION}" ]]; then
  echo "Error: could not determine the version to push." >&2
  exit 1
fi

# Trivy would pull an image that is not here, and scan that instead.
for tag in "${VERSION}" latest; do
  docker image inspect "${IMAGE}:${tag}" > /dev/null 2>&1 || {
    echo "Error: ${IMAGE}:${tag} is not built. Run ./docker-build.sh" >&2
    exit 1
  }
done

if [[ "${VERSION}" != *-SNAPSHOT && "${VERSION}" != latest && "${OVERWRITE:-0}" != 1 ]]; then
  if found=$(docker buildx imagetools inspect "${IMAGE}:${VERSION}" --format '{{.Manifest.Digest}}' 2>&1); then
    # The same image is allowed, so a push that failed before :latest can be run again.
    [[ "$(docker image inspect "${IMAGE}:${VERSION}" --format '{{json .RepoDigests}}')" == *"${IMAGE}@${found}"* ]] || {
      echo "Error: ${IMAGE}:${VERSION} is already published. Set OVERWRITE=1 to replace it." >&2
      exit 1
    }
  elif [[ "${found}" != *": not found"* ]]; then
    echo "Error: could not check whether ${IMAGE}:${VERSION} is published: ${found}" >&2
    exit 1
  fi
fi

if [[ "${SKIP_SCAN:-0}" == 1 ]]; then
  echo "Warning: skipping the vulnerability scan (SKIP_SCAN=1)" >&2
else
  for tag in "${VERSION}" latest; do
    echo "Scanning ${IMAGE}:${tag}"
    trivy image --scanners vuln --ignore-unfixed --severity HIGH,CRITICAL \
      --exit-code 1 --no-progress "${IMAGE}:${tag}" || {
      echo "Error: not pushed: the scan failed or found vulnerabilities that have a fix." >&2
      echo "       Rebuild with the fixes, or record an exception in .trivyignore." >&2
      exit 1
    }
  done
fi

echo "Pushing ${IMAGE}:${VERSION} and ${IMAGE}:latest"
docker push "${IMAGE}:${VERSION}"
docker push "${IMAGE}:latest"

echo "Done. Pushed:"
echo "  ${IMAGE}:${VERSION}"
echo "  ${IMAGE}:latest"
