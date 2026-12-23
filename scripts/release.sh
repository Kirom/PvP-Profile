#!/bin/bash

# Release helper script for PvP Profile
#
# Automates the full release flow:
#   1. (optional) Bump Retail/Classic/Forever interface versions in the TOC files
#   2. Update the Game Version badge in README.md
#   3. Scaffold ReleaseNotes/vX.Y.Z.md from a template (REQUIRED: the release
#      workflow copies this file to CHANGELOG.md, so a release without it fails)
#   4. Commit, tag and push -> triggers the GitHub Actions release pipeline
#
# Usage:
#   scripts/release.sh [VERSION] [options]
#
# Options:
#   --retail   <interface>   New Retail interface number   (e.g. 120005)
#   --classic  <interface>   New Classic interface number  (e.g. 50504)
#   --forever  <interface>   New Forever interface number  (e.g. 16001)
#   --notes    <text>        One-line summary for the release notes / commit
#   --type     <type>        Release type label (default: "Patch Release")
#   -y, --yes                Skip confirmation prompts (non-interactive)
#   --dry-run                Make file changes but do NOT commit/tag/push
#   -h, --help               Show this help
#
# Examples:
#   scripts/release.sh 1.0.13 --classic 50504 --notes "MoP Classic 5.5.4 compat"
#   scripts/release.sh 1.1.0 --retail 120100 --type "Minor Release" -y

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Portable in-place sed (BSD/macOS requires -i '', GNU requires -i)
sed_i() {
    if sed --version >/dev/null 2>&1; then
        sed -i "$@"
    else
        sed -i '' "$@"
    fi
}

RETAIL_TOC="PvPProfile.toc"
CLASSIC_TOC="PvPProfile_Classic.toc"
FOREVER_TOC="PvPProfile_Camelot.toc" # WoW Forever, "Camelot" is its TOC suffix
REPO_URL="https://github.com/Kirom/PvP-Profile"
DISCORD_URL="https://discord.gg/5sMTavfNsE"

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
NEW_VERSION=""
NEW_RETAIL_INTERFACE=""
NEW_CLASSIC_INTERFACE=""
NEW_FOREVER_INTERFACE=""
NOTES=""
RELEASE_TYPE="Patch Release"
ASSUME_YES=false
DRY_RUN=false

print_help() {
    sed -n '3,27p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --retail)   NEW_RETAIL_INTERFACE="$2"; shift 2 ;;
        --classic)  NEW_CLASSIC_INTERFACE="$2"; shift 2 ;;
        --forever)  NEW_FOREVER_INTERFACE="$2"; shift 2 ;;
        --notes)    NOTES="$2"; shift 2 ;;
        --type)     RELEASE_TYPE="$2"; shift 2 ;;
        -y|--yes)   ASSUME_YES=true; shift ;;
        --dry-run)  DRY_RUN=true; shift ;;
        -h|--help)  print_help ;;
        -*)         echo -e "${RED}❌ Unknown option: $1${NC}"; exit 1 ;;
        *)
            if [ -z "$NEW_VERSION" ]; then NEW_VERSION="$1"; shift
            else echo -e "${RED}❌ Unexpected argument: $1${NC}"; exit 1; fi
            ;;
    esac
done

echo -e "${BLUE}🚀 PvP Profile Release Helper${NC}"
echo "======================================="

confirm() {
    # confirm "message" -> returns 0 on yes
    if [ "$ASSUME_YES" = true ]; then return 0; fi
    read -p "$1 (y/N): " -n 1 -r
    echo
    [[ $REPLY =~ ^[Yy]$ ]]
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
validate_version() {
    if [[ ! $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo -e "${RED}❌ Invalid version format. Use semantic versioning (e.g., 1.0.1)${NC}"
        exit 1
    fi
}

validate_interface() {
    # 5 or 6 digit interface number
    if [[ ! $1 =~ ^[0-9]{5,6}$ ]]; then
        echo -e "${RED}❌ Invalid interface number '$1' (expected 5-6 digits, e.g. 120005)${NC}"
        exit 1
    fi
}

# Convert interface number to version string: 120005 -> 12.0.5, 50504 -> 5.5.4, 16001 -> 1.60.1
convert_interface_to_version() {
    local interface_num=$1
    if [[ ${#interface_num} -eq 6 ]]; then
        echo "$((10#${interface_num:0:2})).$((10#${interface_num:2:2})).$((10#${interface_num:4:2}))"
    elif [[ ${#interface_num} -eq 5 ]]; then
        echo "$((10#${interface_num:0:1})).$((10#${interface_num:1:2})).$((10#${interface_num:3:2}))"
    else
        echo "unknown"
    fi
}

extract_interface_version() {
    local toc_file=$1
    if [ -f "$toc_file" ]; then
        local interface_line
        interface_line=$(grep "^## Interface:" "$toc_file" | head -1)
        if [[ $interface_line =~ Interface:[[:space:]]*([0-9]+) ]]; then
            echo "${BASH_REMATCH[1]}"
        fi
    fi
}

set_toc_interface() {
    local toc_file=$1 new_interface=$2
    if [ ! -f "$toc_file" ]; then
        echo -e "${RED}❌ $toc_file not found!${NC}"; exit 1
    fi
    sed_i "s/^## Interface:.*/## Interface: ${new_interface}/" "$toc_file"
    echo -e "${GREEN}✅ ${toc_file}: Interface -> ${new_interface}${NC}"
}

update_interface_versions_in_readme() {
    local retail_version=$1 classic_version=$2 forever_version=$3 readme_file="README.md"
    [ -f "$readme_file" ] || { echo -e "${RED}❌ README.md not found!${NC}"; return 1; }
    local new_badge="[![Interface Version](https://img.shields.io/badge/Game%20Version-${retail_version}%20|%20${classic_version}%20|%20${forever_version}-brightgreen)](${REPO_URL})"
    awk -v new_badge="$new_badge" '
        /\[!\[Interface Version\]/ { print new_badge; next }
        { print }
    ' "$readme_file" > "${readme_file}.tmp" && mv "${readme_file}.tmp" "$readme_file"
    echo -e "${GREEN}✅ README.md badge -> ${retail_version} | ${classic_version} | ${forever_version}${NC}"
}

create_release_notes() {
    local version=$1 retail_version=$2 classic_version=$3 forever_version=$4 notes=$5 release_type=$6
    local notes_file="ReleaseNotes/v${version}.md"
    local date_str
    date_str=$(date "+%B %-d, %Y" 2>/dev/null || date "+%B %d, %Y")

    if [ -f "$notes_file" ]; then
        echo -e "${GREEN}✅ Release notes already exist: ${notes_file}${NC}"
        return 0
    fi

    mkdir -p ReleaseNotes
    local change_body
    if [ -n "$notes" ]; then
        change_body="- ${notes}"
    else
        change_body="- TODO: describe the changes in this release"
    fi

    cat > "$notes_file" <<EOF
# PvP Profile v${version} Release Notes

**Release Date:** ${date_str}
**Type:** ${release_type}
**Compatibility:**
- **Retail**: World of Warcraft (${retail_version})
- **MoP Classic**: Mists of Pandaria Classic (${classic_version})
- **Forever**: World of Warcraft: Forever (${forever_version})

---

## 🔄 Changes

${change_body}

## 📞 **Support**

- **Discord**: [Join our Discord server](${DISCORD_URL})
- **GitHub Issues**: [GitHub Issues](${REPO_URL}/issues)
- **Documentation**: Full documentation available in the repository

---

**Happy PvP hunting!** 🗡️⚔️
EOF
    echo -e "${GREEN}✅ Created release notes: ${notes_file}${NC}"
    if [ -z "$notes" ]; then
        echo -e "${YELLOW}⚠️  No --notes provided; please review/edit ${notes_file} before continuing.${NC}"
    fi
}

# ---------------------------------------------------------------------------
# Pre-flight checks
# ---------------------------------------------------------------------------
[ -f "$RETAIL_TOC" ] || { echo -e "${RED}❌ $RETAIL_TOC not found! Run from repo root.${NC}"; exit 1; }

# Apply interface bumps (if requested) BEFORE reading current values
if [ -n "$NEW_RETAIL_INTERFACE" ]; then
    validate_interface "$NEW_RETAIL_INTERFACE"
    set_toc_interface "$RETAIL_TOC" "$NEW_RETAIL_INTERFACE"
fi
if [ -n "$NEW_CLASSIC_INTERFACE" ]; then
    validate_interface "$NEW_CLASSIC_INTERFACE"
    set_toc_interface "$CLASSIC_TOC" "$NEW_CLASSIC_INTERFACE"
fi
if [ -n "$NEW_FOREVER_INTERFACE" ]; then
    validate_interface "$NEW_FOREVER_INTERFACE"
    set_toc_interface "$FOREVER_TOC" "$NEW_FOREVER_INTERFACE"
fi

# Read effective interface versions from TOC files (source of truth)
echo -e "${BLUE}🔍 Reading interface versions from TOC files...${NC}"
RETAIL_INTERFACE=$(extract_interface_version "$RETAIL_TOC")
CLASSIC_INTERFACE=$(extract_interface_version "$CLASSIC_TOC")
FOREVER_INTERFACE=$(extract_interface_version "$FOREVER_TOC")
[ -n "$RETAIL_INTERFACE" ]  || { echo -e "${RED}❌ Could not read interface from $RETAIL_TOC${NC}"; exit 1; }
[ -n "$CLASSIC_INTERFACE" ] || { echo -e "${RED}❌ Could not read interface from $CLASSIC_TOC${NC}"; exit 1; }
[ -n "$FOREVER_INTERFACE" ] || { echo -e "${RED}❌ Could not read interface from $FOREVER_TOC${NC}"; exit 1; }

RETAIL_VERSION=$(convert_interface_to_version "$RETAIL_INTERFACE")
CLASSIC_VERSION=$(convert_interface_to_version "$CLASSIC_INTERFACE")
FOREVER_VERSION=$(convert_interface_to_version "$FOREVER_INTERFACE")

echo -e "${BLUE}📋 Interface versions:${NC}"
echo -e "   Retail:  ${GREEN}$RETAIL_VERSION${NC} (Interface: $RETAIL_INTERFACE)"
echo -e "   Classic: ${GREEN}$CLASSIC_VERSION${NC} (Interface: $CLASSIC_INTERFACE)"
echo -e "   Forever: ${GREEN}$FOREVER_VERSION${NC} (Interface: $FOREVER_INTERFACE)"

# Update README badge
update_interface_versions_in_readme "$RETAIL_VERSION" "$CLASSIC_VERSION" "$FOREVER_VERSION"

# Get current version from the latest tag
CURRENT_VERSION=$(git describe --tags --abbrev=0 2>/dev/null || echo "unknown")
CURRENT_VERSION=${CURRENT_VERSION#v}
echo -e "${BLUE}📋 Current version: ${GREEN}$CURRENT_VERSION${NC}"

# Branch check
CURRENT_BRANCH=$(git branch --show-current)
if [ "$CURRENT_BRANCH" != "main" ] && [ "$CURRENT_BRANCH" != "master" ]; then
    echo -e "${YELLOW}⚠️  On branch '$CURRENT_BRANCH' (not main/master).${NC}"
    confirm "Continue anyway?" || exit 1
fi

# Get new version
if [ -z "$NEW_VERSION" ]; then
    echo -e "${BLUE}🔢 Enter new version (current: $CURRENT_VERSION):${NC}"
    read -r NEW_VERSION
fi
validate_version "$NEW_VERSION"

if git tag -l "v$NEW_VERSION" | grep -q "v$NEW_VERSION"; then
    echo -e "${RED}❌ Tag v$NEW_VERSION already exists!${NC}"; exit 1
fi

# Scaffold release notes (REQUIRED by the release workflow)
create_release_notes "$NEW_VERSION" "$RETAIL_VERSION" "$CLASSIC_VERSION" "$FOREVER_VERSION" "$NOTES" "$RELEASE_TYPE"

# Show all staged changes
echo -e "\n${BLUE}📋 Pending changes:${NC}"
git --no-pager diff --stat
git status --porcelain

# Dry run stops here
if [ "$DRY_RUN" = true ]; then
    echo -e "\n${YELLOW}🧪 Dry run: file changes made but nothing committed/tagged/pushed.${NC}"
    echo -e "${BLUE}   Review the changes, then re-run without --dry-run.${NC}"
    exit 0
fi

# Confirm
echo
confirm "🤔 Commit, tag and push release v$NEW_VERSION?" || {
    echo -e "${YELLOW}🔙 Release cancelled. File changes left in working tree for review.${NC}"
    exit 1
}

# Commit everything related to the release
COMMIT_MSG="Release v$NEW_VERSION (interface $RETAIL_VERSION/$CLASSIC_VERSION/$FOREVER_VERSION)"
[ -n "$NOTES" ] && COMMIT_MSG="$COMMIT_MSG: $NOTES"

echo -e "${BLUE}💾 Committing...${NC}"
git add README.md "$RETAIL_TOC" "$CLASSIC_TOC" "$FOREVER_TOC" "ReleaseNotes/v${NEW_VERSION}.md"
# Nothing is staged when the notes were committed earlier and no interface changed
git diff --cached --quiet || git commit -m "$COMMIT_MSG"

echo -e "${BLUE}🏷️  Tagging v$NEW_VERSION...${NC}"
git tag "v$NEW_VERSION" -m "Release version $NEW_VERSION (Interface: $RETAIL_VERSION/$CLASSIC_VERSION/$FOREVER_VERSION)"

echo -e "${BLUE}⬆️  Pushing...${NC}"
git push origin "$CURRENT_BRANCH"
git push origin "v$NEW_VERSION"

echo -e "${GREEN}✅ Release v$NEW_VERSION created successfully!${NC}"
echo "======================================="
echo -e "${BLUE}🔗 GitHub Actions will now build & publish (GitHub release, CurseForge, Wago, WowUp).${NC}"
REPO_PATH=$(git config --get remote.origin.url | sed 's/.*github.com[:/]\([^.]*\).*/\1/')
echo -e "${BLUE}🌐 Monitor:${NC} https://github.com/${REPO_PATH}/actions"
echo -e "${GREEN}🎉 Release process initiated!${NC}"
