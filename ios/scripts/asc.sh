# Sourced by the listing tasks from ios/. Keep each run's staging area private.
: "${ASC_APP_ID:?run this through make in ios/, which sets ASC_APP_ID}"
fail() { echo "$*" >&2; exit 1; }

case "${PLATFORM:-}" in
  "") platforms="IOS MAC_OS" ;;
  ios) platforms=IOS ;;
  macos) platforms=MAC_OS ;;
  *) fail "PLATFORM must be ios or macos" ;;
esac
mkdir -p build
stage=$(mktemp -d build/listing.XXXXXX)
trap 'rm -rf "$stage"' EXIT
shopt -s nullglob
editable=PREPARE_FOR_SUBMISSION,DEVELOPER_REJECTED,REJECTED,METADATA_REJECTED,INVALID_BINARY

# Downloads follow the Store. Validation, uploads and release checks follow the
# app target, even when older releases are kept alongside the current text.
target() {
  case "$1" in
    IOS) name=ios; version=${IOS_VERSION:-${VERSION:-}} ;;
    MAC_OS) name=macos; version=${MACOS_VERSION:-${VERSION:-}} ;;
  esac
  if [[ -z "$version" && "$2" != download ]]; then
    version=$(awk '$1 == "MARKETING_VERSION" {print $3}' Config/App.xcconfig)
  fi
  if [[ -n "$version" || "$2" != download ]]; then
    check_version "$version"
  fi
}

check_version() {
  [[ "$1" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || fail "Invalid $name version '$1'"
}

# Removed versions can still carry the old READY_FOR_SALE spelling. A version
# absent on one platform is normal for releases predating the Mac app.
download_version() {
  target "$1" download
  version=$(asc versions list --platform "$1" --paginate --output json |
    jq -r --arg wanted "$version" --arg drafts "$editable,READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW" '
      ($drafts | split(",")) as $states |
      [.data[].attributes |
        (.appVersionState // .appStoreState) as $state |
        if $wanted != "" then select(.versionString == $wanted)
        elif ($states | index($state)) != null then .priority = 1
        elif $state == "READY_FOR_DISTRIBUTION" or $state == "READY_FOR_SALE" then .priority = 0
        else empty end] |
      max_by(.priority, .createdDate).versionString // empty')
  if [[ -z "$version" ]]; then
    echo "No matching $name version" >&2
  else
    check_version "$version"
  fi
}

# Resolve every selected platform before the first write.
editable_versions() {
  local platform
  for platform in $platforms; do
    target "$platform" upload
    asc versions list --platform "$platform" --version "$version" --state "$editable" --output json |
      jq -er --arg version "$version" --arg platform "$platform" --arg editable "$editable" '
        .data | select(length == 1) | .[0] |
        select(.attributes.versionString == $version and .attributes.platform == $platform) |
        (.attributes.appVersionState // .attributes.appStoreState) as $state |
        select(($editable | split(",") | index($state)) != null) |
        .id | strings | select(length > 0)' >"$stage/$platform.id" ||
      fail "Expected one editable $name version $version"
  done
}

primary_locale() {
  asc apps view --id "$ASC_APP_ID" --output json | jq -er '.data.attributes.primaryLocale | strings | select(length > 0)'
}

# Replace only after every pull succeeded. The backup also keeps uncommitted edits.
install_download() {
  local destination=$1 backup
  if [[ -d "$destination" ]]; then
    backup=$(mktemp -d "build/previous-${destination##*/}.XXXXXX")
    mv "$destination" "$backup/"
    echo "Previous $destination saved in $backup/"
  fi
  if ! mv "$stage/next" "$destination"; then
    if [[ -n "${backup:-}" ]]; then mv "$backup/${destination##*/}" "$destination"; fi
    fail "Could not install $destination"
  fi
}
