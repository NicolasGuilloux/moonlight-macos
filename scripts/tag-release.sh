#!/bin/sh
# Tags the release built from HEAD as v<MARKETING_VERSION> and pushes the tag to origin.
#
# Moonshine numbers its releases 0.y.z (MARKETING_VERSION in Moonlight.xcodeproj), starting at 0.1.0; the build
# number (CFBundleVersion) is the commit count, set by Limelight/build-number.sh, so it only grows. The tags
# inherited from Moonlight macOS (v-mac-1.1.0, v0.2.0 … v1.5.0) are not Moonshine's: keep them out of this clone
# (`git config remote.upstream.tagOpt --no-tags`), or a new tag collides with one of them.
#
#   scripts/tag-release.sh            tag HEAD and push the tag
#   scripts/tag-release.sh --dry-run  only say what it would do
set -eu
cd "$(dirname "$0")/.."

fail() {
    echo "tag-release: $*" >&2
    exit 1
}

VERSION=$(sed -n 's/^[[:space:]]*MARKETING_VERSION = \(.*\);$/\1/p' Moonlight.xcodeproj/project.pbxproj | sort -u)
[ -n "$VERSION" ] || fail "no MARKETING_VERSION in Moonlight.xcodeproj"
[ "$(echo "$VERSION" | wc -l | tr -d ' ')" = 1 ] || fail "MARKETING_VERSION differs between configurations: $(echo $VERSION)"
echo "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || fail "MARKETING_VERSION $VERSION isn't x.y.z"

TAG="v$VERSION"
BUILD=$(git rev-list --count HEAD)
git diff --quiet HEAD -- || fail "uncommitted changes: commit the release first"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && fail "$TAG already exists here: raise MARKETING_VERSION"
git ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null 2>&1 && fail "$TAG already exists on origin"

# Never older than a release already tagged (a downgrade): only Moonshine's own vX.Y.Z tags count.
LATEST=$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sed 's/^v//' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
if [ -n "$LATEST" ]; then
    NEWEST=$(printf '%s\n%s\n' "$LATEST" "$VERSION" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
    [ "$NEWEST" = "$VERSION" ] || fail "$TAG is older than v$LATEST"
fi

if [ "${1:-}" = "--dry-run" ]; then
    echo "Would tag $(git rev-parse --short HEAD) as $TAG (Moonshine $VERSION, build $BUILD) and push it to origin."
    exit 0
fi
git tag -a "$TAG" -m "Moonshine $VERSION (build $BUILD)"
git push origin "refs/tags/$TAG"
echo "Tagged $TAG: Moonshine $VERSION, build $BUILD."
