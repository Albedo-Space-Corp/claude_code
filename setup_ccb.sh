#!/bin/bash

# Claude Code Bedrock Setup Script
# This script automates the installation of all tools needed for Claude Code with AWS Bedrock
#
# REQUIREMENTS:
#   - Run this AFTER installing WSL Ubuntu (or on macOS)
#   - Your user must have sudo privileges (the script will prompt for password when needed)
#   - Do NOT run this script with sudo - run it as your normal user
#
# USAGE:
#   bash setup_ccb.sh
#   bash <(curl -fsSL https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/setup_ccb.sh)

set -e  # Exit on any error

# If running from process substitution (bash <(curl ...)), re-download to a
# temp file and re-exec. sudo closes non-standard file descriptors on Linux,
# which kills the fd bash is reading the script from.
if [[ "${BASH_SOURCE[0]}" == /dev/fd/* ]] || [[ "${BASH_SOURCE[0]}" == /proc/self/fd/* ]]; then
    _tmpfile=$(mktemp /tmp/setup_ccb.XXXXXX.sh)
    curl -fsSL "https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/setup_ccb.sh" -o "$_tmpfile"
    bash "$_tmpfile" "$@"
    _exit=$?
    rm -f "$_tmpfile"
    exit $_exit
fi

# ── Configuration ───────────────────────────────────────────────────────────
ACCOUNT_ID="188343044386"  # prod-it01 (commercial) — hosts Bedrock + plugin marketplace
GC_ACCOUNT_ID="479469912381"  # gc-prod-it01 (GovCloud) — hosts GovCloud Bedrock
REFERENCE_URL="https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/settings.json.reference"
# ────────────────────────────────────────────────────────────────────────────

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

print_status() { echo -e "${BLUE}==>${NC} $1"; }
print_success() { echo -e "${GREEN}✓${NC} $1"; }
print_warning() { echo -e "${YELLOW}⚠${NC} $1"; }
print_error() { echo -e "${RED}✗${NC} $1"; }
command_exists() { command -v "$1" >/dev/null 2>&1; }

# Detect OS
OS="$(uname -s)"
case "${OS}" in
    Linux*)  MACHINE=Linux ;;
    Darwin*) MACHINE=Mac ;;
    *)       print_error "Unsupported OS: ${OS}"; exit 1 ;;
esac

# Detect user's login shell
USER_SHELL="$(basename "$SHELL")"
if [ "$USER_SHELL" = "zsh" ]; then
    SHELL_RC="$HOME/.zshrc"
elif [ "$USER_SHELL" = "bash" ]; then
    SHELL_RC="$HOME/.bashrc"
elif [ "$MACHINE" = "Mac" ]; then
    SHELL_RC="$HOME/.zshrc"
else
    SHELL_RC="$HOME/.bashrc"
fi

echo -e "${GREEN}"
echo "╔════════════════════════════════════════════════════════════╗"
echo "║   Claude Code Bedrock Setup Script                        ║"
echo "║   Installing tools and configuring environment            ║"
echo "╚════════════════════════════════════════════════════════════╝"
echo -e "${NC}"
print_status "OS: $MACHINE | Shell: $USER_SHELL ($SHELL_RC)"

# ── Step 1: System packages ────────────────────────────────────────────────
if [ "$MACHINE" = "Linux" ]; then
    print_status "Updating system packages..."
    sudo apt-get update -y >> /dev/null 2>&1 || print_warning "apt update had issues, continuing..."

    print_status "Installing basic tools (curl, unzip, jq, xdg-utils, build-essential)..."
    sudo apt-get install -y curl unzip jq build-essential xdg-utils python3-pip >> /dev/null 2>&1 || print_warning "Some packages failed, continuing..."

    # WSL-specific packages
    if grep -q microsoft /proc/version 2>/dev/null; then
        sudo apt-get install -y wslu >> /dev/null 2>&1 || print_warning "wslu install failed, continuing..."
    fi

    print_success "System packages installed"

elif [ "$MACHINE" = "Mac" ]; then
    # macOS: Homebrew for packages not available natively
    if ! command_exists brew; then
        print_status "Installing Homebrew..."
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

        if [ -f /opt/homebrew/bin/brew ]; then
            if ! grep -q 'eval "$(/opt/homebrew/bin/brew shellenv)"' "$SHELL_RC" 2>/dev/null; then
                echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> "$SHELL_RC"
            fi
            eval "$(/opt/homebrew/bin/brew shellenv)"
        elif [ -f /usr/local/bin/brew ]; then
            if ! grep -q 'eval "$(/usr/local/bin/brew shellenv)"' "$SHELL_RC" 2>/dev/null; then
                echo 'eval "$(/usr/local/bin/brew shellenv)"' >> "$SHELL_RC"
            fi
            eval "$(/usr/local/bin/brew shellenv)"
        fi
        print_success "Homebrew installed"
    fi

    if ! command_exists jq; then
        print_status "Installing jq..."
        if command_exists brew; then
            brew install jq
        else
            mkdir -p "$HOME/.local/bin"
            JQ_ARCH="amd64"
            if [ "$(uname -m)" = "arm64" ]; then JQ_ARCH="arm64"; fi
            curl -fsSL "https://github.com/jqlang/jq/releases/latest/download/jq-macos-${JQ_ARCH}" -o "$HOME/.local/bin/jq"
            chmod +x "$HOME/.local/bin/jq"
        fi
        print_success "jq installed"
    fi
fi

# ── Step 2: AWS CLI ────────────────────────────────────────────────────────
if command_exists aws; then
    print_success "AWS CLI already installed ($(aws --version 2>&1 | head -1))"
elif [ "$MACHINE" = "Mac" ]; then
    print_status "Installing AWS CLI via official macOS installer..."
    curl -fsSL "https://awscli.amazonaws.com/AWSCLIV2.pkg" -o /tmp/AWSCLIV2.pkg
    sudo installer -pkg /tmp/AWSCLIV2.pkg -target /
    rm -f /tmp/AWSCLIV2.pkg
    print_success "AWS CLI installed"
else
    print_status "Installing AWS CLI v2..."
    curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o /tmp/awscliv2.zip
    (cd /tmp && unzip -qo awscliv2.zip)
    sudo /tmp/aws/install --update 2>/dev/null || sudo /tmp/aws/install
    rm -rf /tmp/aws /tmp/awscliv2.zip
    print_success "AWS CLI v2 installed"
fi

# ── Step 3: AWS profile ───────────────────────────────────────────────────
# We use the MODERN sso-session format (CLI v2.9+), NOT the legacy inline
# format. The sso-session block holds an OIDC refresh token, which lets the
# AWS CLI / Claude Code silently re-mint the access token in the background
# (up to the IIC "background session" window, currently 7 days) instead of
# stalling on an interactive browser login mid-session. The profile references
# the session via `sso_session =`; Claude only knows the profile name, follows
# that pointer, and gets silent refresh for free. The legacy inline format
# (sso_start_url etc. directly in the profile) has NO refresh token, so it
# forces interactive re-auth the moment the ~8h access token expires.
print_status "Configuring AWS profiles (prod-it01-bedrock + gc-prod-it01-bedrock, sso-session format)..."
mkdir -p ~/.aws

# Canonical target: one sso-session block + a profile that references it.
CANONICAL_BLOCK="[sso-session albedo-commercial]
sso_start_url = https://albedo.awsapps.com/start
sso_region = us-west-2
sso_registration_scopes = sso:account:access

[profile prod-it01-bedrock]
sso_session = albedo-commercial
sso_account_id = $ACCOUNT_ID
sso_role_name = AlbedoBedrockUsers
region = us-west-2
output = json

[sso-session albedo-gc]
sso_start_url = https://start.us-gov-home.awsapps.com/directory/albedo-gc
sso_region = us-gov-west-1
sso_registration_scopes = sso:account:access

[profile gc-prod-it01-bedrock]
sso_session = albedo-gc
sso_account_id = $GC_ACCOUNT_ID
sso_role_name = AlbedoBedrockUsers
region = us-gov-west-1
output = json"

if [ ! -f ~/.aws/config ]; then
    printf '%s\n' "$CANONICAL_BLOCK" > ~/.aws/config
    print_success "AWS config created (sso-session + prod-it01-bedrock profile)"
else
    # Idempotent migration: strip any existing albedo-commercial session and
    # prod-it01-bedrock profile (legacy OR modern), then prepend the canonical
    # blocks. Everything else in the file (other profiles, comments) is
    # preserved verbatim. Back up first.
    BACKUP=~/.aws/config.bak.$(date +%Y%m%d_%H%M%S)
    cp ~/.aws/config "$BACKUP"

    REMAINDER=$(awk '
        /^\[/ {
            if ($0 ~ /^\[(profile[[:space:]]+(prod-it01-bedrock|gc-prod-it01-bedrock)|sso-session[[:space:]]+(albedo-commercial|albedo-gc))\][[:space:]]*$/) { skip=1; next }
            skip=0
        }
        !skip
    ' ~/.aws/config)

    {
        printf '%s\n\n' "$CANONICAL_BLOCK"
        printf '%s\n' "$REMAINDER"
    } | cat -s > ~/.aws/config.new
    mv ~/.aws/config.new ~/.aws/config

    if grep -q "\[profile prod-it01-bedrock\]" "$BACKUP" 2>/dev/null; then
        print_success "prod-it01-bedrock migrated to sso-session format (backup: $BACKUP)"
        print_warning "Next 'aws sso login' re-registers the client (one browser prompt); after that, silent refresh."
    else
        print_success "sso-session + prod-it01-bedrock profile added (backup: $BACKUP)"
    fi
fi

# Clear cached role credentials so the next login mints fresh creds under the
# new session format. A stale ~/.aws/cli/cache entry would otherwise keep the
# old short-lived creds alive until they expire on their original schedule.
rm -f ~/.aws/cli/cache/*.json 2>/dev/null || true

# ── Step 4: Shell environment ──────────────────────────────────────────────
print_status "Configuring shell environment..."
if ! grep -q "# Disable AWS CLI pager" "$SHELL_RC" 2>/dev/null; then
    cat >> "$SHELL_RC" << 'EOF'

# Disable AWS CLI pager
export AWS_PAGER=""
EOF

    if [ "$MACHINE" = "Linux" ] && grep -q microsoft /proc/version 2>/dev/null; then
        cat >> "$SHELL_RC" << 'EOF'

# Enable browser opening from WSL for AWS SSO
export BROWSER=wslview
EOF
    fi
    print_success "Shell configuration added"
else
    print_success "Shell configuration already present"
fi

# GovCloud launcher. Partition MUST be selected via a --settings file, not shell
# env: settings.json's env block overrides shell env vars, so an
# `AWS_REGION=us-gov-west-1 claude` alias is silently defeated by the commercial
# region in settings.json (gov model ID then hits the commercial endpoint -> 400
# invalid model). A --settings file instead LAYERS on top of the base
# settings.json (hooks/plugins/statusline inherited) and its env block wins.
#
# gov.settings.json pins the gov profile/region and a us-gov. model ID for
# every tier. The /model picker emits valid us-gov. IDs, but its alias targets
# follow Claude Code's catalog, not what this account has been granted: some
# land on an older model or one gov doesn't serve, and any can move with a
# Claude Code release. Pinning every tier keeps gov on models granted here.
# Model is set via ANTHROPIC_DEFAULT_OPUS_MODEL + "model":"opus" so the alias
# resolves through the pin (a raw gov model string in the "model" field is
# ignored across files). Pinning Haiku keeps background tasks off the primary
# model; gov publishes no 1M Haiku profile, so that pin carries no [1m] suffix.
# The Fable pin carries none either, because Fable's window is natively 1M.
# "model" stays opus, so Fable is opt-in per session.
#
# KEEP_MARKETPLACE_ON_FAILURE: the marketplace refresh that runs in the
# background after startup does a `git pull` on the marketplace remote, which
# authenticates with the current AWS credentials. With stale credentials that
# pull fails, and the default response is a full re-clone that fails the same
# way — every session, each git operation waiting out a 120s timeout. This keeps
# the existing clone instead; `/plugin marketplace update` still pulls with live
# credentials.
mkdir -p ~/.claude
cat > ~/.claude/gov.settings.json << 'EOF'
{
  "awsAuthRefresh": "aws sso login --profile gc-prod-it01-bedrock",
  "env": {
    "CLAUDE_CODE_USE_BEDROCK": "1",
    "AWS_PROFILE": "gc-prod-it01-bedrock",
    "AWS_REGION": "us-gov-west-1",
    "ANTHROPIC_DEFAULT_OPUS_MODEL": "us-gov.anthropic.claude-opus-5-5[1m]",
    "ANTHROPIC_DEFAULT_SONNET_MODEL": "us-gov.anthropic.claude-sonnet-5-5[1m]",
    "ANTHROPIC_DEFAULT_HAIKU_MODEL": "us-gov.anthropic.claude-haiku-5-5",
    "ANTHROPIC_DEFAULT_FABLE_MODEL": "us-gov.anthropic.claude-fable-5-2",
    "CLAUDE_CODE_PLUGIN_KEEP_MARKETPLACE_ON_FAILURE": "1"
  },
  "model": "opus"
}
EOF
print_success "GovCloud settings written (~/.claude/gov.settings.json)"

# claude-gov launcher (bare `claude` stays commercial via the base settings.json).
if ! grep -q "# Claude Code GovCloud launcher" "$SHELL_RC" 2>/dev/null; then
    cat >> "$SHELL_RC" << 'EOF'

# Claude Code GovCloud launcher
alias claude-gov='claude --settings ~/.claude/gov.settings.json'
EOF
    print_success "claude-gov launcher added to $SHELL_RC"
    print_warning "Open a NEW terminal (or run: source \"$SHELL_RC\") before 'claude-gov' works"
else
    print_success "claude-gov launcher already present"
fi

# /albedo-update: a user-level slash command that re-runs the published update
# script from inside a session, so new GovCloud pins reach users without them
# remembering this script exists. Rewritten on every run, so it stays current.
# Byte-identical to the copy in setup_ccb.ps1 (tests/test_albedo_update_command.py).
mkdir -p ~/.claude/commands
cat > ~/.claude/commands/albedo-update.md << 'EOF'
---
description: Update this machine's Albedo Claude Code Bedrock setup to the latest release (GovCloud model pins, AWS profiles, plugin marketplace)
disable-model-invocation: true
---

Update this machine's Albedo Claude Code Bedrock setup by running Albedo's published update script. It re-applies the latest release: both AWS SSO profiles, `~/.claude/settings.json`, the GovCloud model pins in `~/.claude/gov.settings.json`, the `claude-gov` launcher, this command, and the plugin marketplace. It does not reinstall Claude Code itself; `claude update` does that.

1. Run exactly one of these with the Bash tool, chosen by the OS, with a 10-minute timeout. The command clears the session's AWS variables first, because a `claude-gov` or Claude Desktop session sets them for its own partition and the script must use `~/.aws/config`. If it times out, do not run it again; report the timeout.
   - macOS or Linux:
     ```
     f=$(mktemp /tmp/update_claude_code.XXXXXX) && curl -fsSL https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/update_claude_code.sh -o "$f" && env -u AWS_PROFILE -u AWS_REGION -u AWS_DEFAULT_REGION -u AWS_CONFIG_FILE -u AWS_SHARED_CREDENTIALS_FILE bash "$f" < /dev/null; rc=$?; rm -f "$f"; echo "exit=$rc"
     ```
   - Windows (opens a browser for AWS SSO sign-in):
     ```
     powershell -NoProfile -ExecutionPolicy Bypass -Command "Remove-Item Env:AWS_PROFILE,Env:AWS_REGION,Env:AWS_DEFAULT_REGION,Env:AWS_CONFIG_FILE,Env:AWS_SHARED_CREDENTIALS_FILE -ErrorAction SilentlyContinue; Set-Item Env:CCB_ASSUME_YES 1; irm https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main/update_claude_code.ps1 | iex"
     ```
2. Report the outcome: the exit code, every success, warning and error line the script printed, and the `ANTHROPIC_DEFAULT_*_MODEL` values now in `~/.claude/gov.settings.json`. Print nothing else from that file or from `~/.aws`.
3. Tell the user the new settings apply only to a new session: exit, then start `claude` or `claude-gov` again. If the script says the `claude-gov` launcher was just added, they also need a new terminal or PowerShell window.
4. If it fails, show the failing lines verbatim and stop. Do not edit settings or AWS files by hand, and do not retry with different flags.
EOF
print_success "/albedo-update command written (~/.claude/commands/albedo-update.md)"

# shellcheck source=/dev/null  # path is user-shell dependent, resolved at runtime
source "$SHELL_RC" 2>/dev/null || true

# ── Step 5: Claude Code ───────────────────────────────────────────────────
# CCB_SKIP_CLAUDE_INSTALL=1 skips the binary install (used by
# update_claude_code.sh, which reconfigures existing installs without
# reinstalling Claude Code). PATH is still ensured so later steps find claude.
if [ "${CCB_SKIP_CLAUDE_INSTALL:-0}" = "1" ]; then
    print_status "Skipping Claude Code install (update mode)"
elif command_exists claude; then
    print_success "Claude Code already installed"
else
    print_status "Installing Claude Code..."
    curl -fsSL https://claude.ai/install.sh | bash
    print_success "Claude Code installed"
fi

# Claude Code lives in ~/.local/bin, which a non-login shell does not have on
# PATH. Persist it for future shells and export it for the rest of this run, in
# every branch above: update mode reconfigures machines whose rc may predate
# this line.
if ! grep -q '\.local/bin' "$SHELL_RC" 2>/dev/null; then
    echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$SHELL_RC"
fi
export PATH="$HOME/.local/bin:$PATH"

# ── Step 6: Claude Code Bedrock settings ──────────────────────────────────
print_status "Configuring Claude Code for Bedrock..."

if ! REFERENCE=$(curl -fsSL "$REFERENCE_URL"); then
    print_warning "Failed to download settings.json.reference — skipping Bedrock config"
else
    mkdir -p ~/.claude
    CLAUDE_SETTINGS="$HOME/.claude/settings.json"

    if [ ! -f "$CLAUDE_SETTINGS" ]; then
        echo "$REFERENCE" > "$CLAUDE_SETTINGS"
        print_success "Claude Code settings created"
    else
        BACKUP_FILE="$CLAUDE_SETTINGS.backup.$(date +%Y%m%d_%H%M%S)"
        cp "$CLAUDE_SETTINGS" "$BACKUP_FILE"
        print_warning "Existing settings backed up to $BACKUP_FILE"

        REF_ENV=$(echo "$REFERENCE" | jq '.env')
        REF_AUTH=$(echo "$REFERENCE" | jq -r '.awsAuthRefresh')
        REF_MODE=$(echo "$REFERENCE" | jq -r '.permissions.defaultMode')

        # awsAuthRefresh is force-updated (not set-if-absent) so existing installs
        # pick up the profile-following form. Warn if we're replacing a different
        # value — a user with a custom auth wrapper should know it changed.
        OLD_AUTH=$(jq -r '.awsAuthRefresh // empty' "$CLAUDE_SETTINGS" 2>/dev/null)
        if [ -n "$OLD_AUTH" ] && [ "$OLD_AUTH" != "$REF_AUTH" ]; then
            print_warning "awsAuthRefresh updated to '$REF_AUTH' (was: '$OLD_AUTH'); backup at $BACKUP_FILE"
        fi

        # A top-level "model" pin (written by the /model picker, or a leftover
        # "opusplan" from a pre-v5.2.0 reference) overrides model selection and
        # can wedge the picker so it stops surfacing the full catalog. The
        # commercial reference intentionally has no "model" field — model
        # selection lives in the picker — so migration clears it. (gov.settings.json
        # is written fresh, not merged, so its intentional "model":"opus" is safe.)
        OLD_MODEL=$(jq -r '.model // empty' "$CLAUDE_SETTINGS" 2>/dev/null)
        if [ -n "$OLD_MODEL" ]; then
            print_warning "Removed top-level \"model\": \"$OLD_MODEL\" pin so the /model picker controls selection; backup at $BACKUP_FILE"
        fi

        # Merge reference env + awsAuthRefresh, strip the top-level model pin, and
        # strip any pinned model ARN env vars from older versions so Claude Code's
        # native /model picker takes over. permissions.defaultMode is set only if
        # absent: it keeps new sessions out of auto mode (Claude Code's built-in
        # default) while respecting a mode the user chose deliberately.
        jq --argjson new_env "$REF_ENV" \
           --arg new_auth "$REF_AUTH" \
           --arg new_mode "$REF_MODE" '
          .awsAuthRefresh = $new_auth |
          .env = (.env // {}) + $new_env |
          .permissions.defaultMode //= $new_mode |
          del(.model) |
          del(.env.ANTHROPIC_DEFAULT_OPUS_MODEL,
              .env.ANTHROPIC_DEFAULT_OPUS_MODEL_NAME,
              .env.ANTHROPIC_DEFAULT_OPUS_MODEL_DESCRIPTION,
              .env.ANTHROPIC_DEFAULT_SONNET_MODEL,
              .env.ANTHROPIC_DEFAULT_SONNET_MODEL_NAME,
              .env.ANTHROPIC_DEFAULT_SONNET_MODEL_DESCRIPTION,
              .env.ANTHROPIC_DEFAULT_HAIKU_MODEL,
              .env.ANTHROPIC_DEFAULT_HAIKU_MODEL_NAME,
              .env.ANTHROPIC_DEFAULT_HAIKU_MODEL_DESCRIPTION)
        ' "$CLAUDE_SETTINGS" > /tmp/claude_settings_merged.json

        mv /tmp/claude_settings_merged.json "$CLAUDE_SETTINGS"
        print_success "Claude Code settings merged"
    fi
fi

# ── Step 7: Plugin marketplace ────────────────────────────────────────────
# The clock remedy differs per platform, and this installer serves macOS, Linux
# and WSL, so it cannot suggest w32tm alone.
if [ "$MACHINE" = "Mac" ]; then
    CLOCK_FIX_HINT="sudo sntp -sS time.apple.com"
else
    CLOCK_FIX_HINT="sudo timedatectl set-ntp true (WSL: fix the Windows clock with net start w32time; w32tm /resync /force)"
fi

print_status "Setting up Albedo plugin marketplace..."

# The marketplace is a CodeCommit repository cloned over HTTPS, authorized by
# the caller's own AlbedoBedrockUsers role. Claude Code accepts only
# https / http / ssh / scp-style / host-less file:// marketplace URLs.
#
# The trailing .git is mandatory: without it Claude Code classifies the URL as a
# direct marketplace.json download, sends no credentials, and fails with an
# opaque HTTP 401.
MARKETPLACE_KEY="albedo-claude-plugin-marketplace"
MARKETPLACE_REPO="albedo-plugins"
CODECOMMIT_HOST="git-codecommit.us-west-2.amazonaws.com"
MARKETPLACE_URL="https://${CODECOMMIT_HOST}/v1/repos/${MARKETPLACE_REPO}.git"
KNOWN_MARKETPLACES="$HOME/.claude/plugins/known_marketplaces.json"
MARKETPLACE_CLONE="$HOME/.claude/plugins/marketplaces/$MARKETPLACE_KEY"
CRED_SECTION="credential.${MARKETPLACE_URL}"

# Drop any cached credential for this host first, while the platform credential
# store is still the helper git consults. The AWS helper mints a SigV4 password
# valid for about 15 minutes; a general-purpose store that cached one keeps
# serving the dead value, which surfaces as intermittent 403s that logging in
# again never fixes.
printf 'protocol=https\nhost=%s\npath=v1/repos/%s\n\n' "$CODECOMMIT_HOST" "$MARKETPLACE_REPO" \
    | git credential reject >/dev/null 2>&1 || true
printf 'protocol=https\nhost=%s\n\n' "$CODECOMMIT_HOST" \
    | git credential reject >/dev/null 2>&1 || true
if [ "$MACHINE" = "Mac" ]; then
    while security delete-internet-password -s "$CODECOMMIT_HOST" >/dev/null 2>&1; do :; done
fi

# Authenticate through the AWS CLI git credential helper, scoped to this one
# repository URL so every other remote keeps its own configuration — including
# any other CodeCommit repository, which may need a different AWS profile.
#
# The empty helper entry before the real one is load-bearing. Git consults
# helpers in configuration order, and the platform store is registered unscoped
# (the system gitconfig on macOS), so it would answer first and the AWS helper
# would never run. An empty value resets the inherited list for this repository
# only.
#
# The profile is pinned rather than inherited from the environment because
# claude-gov runs with AWS_PROFILE set to the GovCloud profile, which cannot
# read this commercial repository.
#
# UseHttpPath earns its place twice: the SigV4 signature covers the repository
# path, and git only matches a URL-scoped section when it sends that path.
git config --global --remove-section "$CRED_SECTION" 2>/dev/null || true
git config --global --add "$CRED_SECTION.helper" ""
git config --global --add "$CRED_SECTION.helper" "!aws --profile prod-it01-bedrock codecommit credential-helper \$@"
git config --global "$CRED_SECTION.UseHttpPath" true
print_success "Git credential helper configured for the marketplace repository"

# Register marketplace
mkdir -p "$HOME/.claude/plugins"
OFFICIAL_KEY="claude-plugins-official"
OFFICIAL_LOC="$HOME/.claude/plugins/marketplaces/$OFFICIAL_KEY"
NOW=$(date -u +"%Y-%m-%dT%H:%M:%S.000Z")

# The entry is merged rather than replaced so a hand-set installLocation, and
# any field Claude Code itself added, survive.
if [ -f "$KNOWN_MARKETPLACES" ]; then
    jq --arg key "$MARKETPLACE_KEY" \
       --arg url "$MARKETPLACE_URL" \
       --arg loc "$MARKETPLACE_CLONE" \
       --arg okey "$OFFICIAL_KEY" \
       --arg oloc "$OFFICIAL_LOC" \
       --arg now "$NOW" \
       '.[$key] = ((.[$key] // {}) + {source: {source: "git", url: $url}, installLocation: (.[$key].installLocation // $loc), lastUpdated: $now}) | if has($okey) then . else .[$okey] = {source: {source: "github", repo: "anthropics/claude-plugins-official"}, installLocation: $oloc, lastUpdated: $now} end' \
       "$KNOWN_MARKETPLACES" > /tmp/known_marketplaces_tmp.json
    mv /tmp/known_marketplaces_tmp.json "$KNOWN_MARKETPLACES"
else
    jq -n --arg key "$MARKETPLACE_KEY" \
          --arg url "$MARKETPLACE_URL" \
          --arg loc "$MARKETPLACE_CLONE" \
          --arg okey "$OFFICIAL_KEY" \
          --arg oloc "$OFFICIAL_LOC" \
          --arg now "$NOW" \
          '{($okey): {source: {source: "github", repo: "anthropics/claude-plugins-official"}, installLocation: $oloc, lastUpdated: $now}, ($key): {source: {source: "git", url: $url}, installLocation: $loc, lastUpdated: $now}}' \
          > "$KNOWN_MARKETPLACES"
fi
print_success "Plugin marketplace registered"

# A marketplace may also be declared in settings.json. When that declaration and
# the registration above disagree, Claude Code refuses the marketplace outright:
# "its network source differs from the one declared for it in settings".
MARKETPLACE_SETTINGS="$HOME/.claude/settings.json"
if [ -f "$MARKETPLACE_SETTINGS" ] && jq -e . "$MARKETPLACE_SETTINGS" >/dev/null 2>&1; then
    DECLARED_URL=$(jq -r --arg k "$MARKETPLACE_KEY" '.extraKnownMarketplaces[$k].source.url // empty' "$MARKETPLACE_SETTINGS")
    if [ -n "$DECLARED_URL" ] && [ "$DECLARED_URL" != "$MARKETPLACE_URL" ]; then
        jq --arg k "$MARKETPLACE_KEY" --arg url "$MARKETPLACE_URL" \
           '.extraKnownMarketplaces[$k].source = {source: "git", url: $url}' \
           "$MARKETPLACE_SETTINGS" > /tmp/claude_settings_marketplace.json
        mv /tmp/claude_settings_marketplace.json "$MARKETPLACE_SETTINGS"
        print_success "settings.json marketplace declaration updated to match"
    fi
fi

# Setup never runs `aws sso login`, so a fresh machine legitimately has no
# session yet. Report the specific reason and carry on rather than failing.
#
# Verification gates the cleanup below it. An existing checkout is a working
# marketplace even when its remote is unreachable: Claude Code reads plugins from
# the working tree and needs the remote only to update. Discarding it before the
# replacement is proven would turn "stale but usable" into "no marketplace at
# all" for anyone whose SSO session has lapsed.
print_status "Verifying marketplace access..."
# Interactive credential prompts are disabled for this check. The AWS credential
# helper prints its own diagnostic and returns nothing when it cannot mint a
# password (no SSO session, wrong profile, aws not on PATH, missing
# codecommit:GitPull), and git's response to an empty credential is to ask the
# user for one. That turns a diagnosable failure into "Username for
# 'https://git-codecommit.us-west-2.amazonaws.com'" and a hung installer.
# GIT_ASKPASS is set as well as GIT_TERMINAL_PROMPT, because a configured
# core.askPass would otherwise still be consulted, possibly as a GUI dialog.
if MARKETPLACE_ERR=$(GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=echo git ls-remote "$MARKETPLACE_URL" 2>&1 >/dev/null); then
    print_success "Marketplace repository reachable"

    # A checkout whose origin is any other URL cannot pull from the marketplace.
    # The replacement is known good now, so drop it and let Claude Code clone
    # fresh on launch.
    if [ -d "$MARKETPLACE_CLONE" ]; then
        OLD_ORIGIN=$(git -C "$MARKETPLACE_CLONE" remote get-url origin 2>/dev/null || echo "")
        if [ "$OLD_ORIGIN" != "$MARKETPLACE_URL" ]; then
            rm -rf "$MARKETPLACE_CLONE"
            print_success "Removed a stale marketplace clone (origin was ${OLD_ORIGIN:-unknown})"
        fi
    fi
else
    # git prefixes the credential helper's own output with a newline, so collapse
    # to one line: otherwise the warning prints with a blank first line and the
    # real reason buried underneath.
    MARKETPLACE_ERR="$(printf '%s' "$MARKETPLACE_ERR" | tr '\n' ' ' | sed 's/  */ /g; s/^ *//; s/ *$//')"
    # The two credential failures need different advice, so they are reported
    # separately, and git's own message is always shown. A 403 means the helper
    # produced a password and CodeCommit refused it. "Could not read Username"
    # means the helper produced nothing at all, which no amount of logging in
    # fixes if the cause is a missing profile or an aws that is not on PATH.
    case "$MARKETPLACE_ERR" in
        *403*)
            print_warning "Marketplace credentials were rejected (403)."
            # SigV4 rejects a request signed outside a 15-minute window, and
            # CodeCommit reports that as a bare 403 with nothing about time. The
            # credential helper cannot catch it either: it signs locally and never
            # calls AWS, so it hands git a password that is already invalid. Asking
            # STS is the cheapest way to make AWS state the skew itself.
            SKEW_ERR=$(aws sts get-caller-identity --profile prod-it01-bedrock 2>&1 >/dev/null || true)
            # Only the time-specific messages mean a skew. A bare
            # SignatureDoesNotMatch also covers wrong credentials.
            case "$SKEW_ERR" in
                *"Signature not yet current"*|*"Signature expired"*|*RequestTimeTooSkewed*)
                    print_warning "This machine's clock is too far from AWS for request signing to work."
                    print_warning "Fix the clock, then re-run setup: $CLOCK_FIX_HINT"
                    print_warning "AWS said: $SKEW_ERR" ;;
                *)
                    print_warning "Try: aws sso login --profile prod-it01-bedrock"
                    print_warning "If that does not help, your role may lack codecommit:GitPull or kms:Decrypt." ;;
            esac
            ;;
        *"could not read Username"*|*"terminal prompts disabled"*)
            print_warning "The AWS credential helper returned no credentials."
            print_warning "Check that profile prod-it01-bedrock exists and that aws is on PATH." ;;
        *"not found"*|*404*)
            print_warning "Marketplace repository not found at $MARKETPLACE_URL" ;;
        *)
            print_warning "Could not reach the marketplace." ;;
    esac
    print_warning "git reported: $MARKETPLACE_ERR"
    print_warning "Any marketplace already on this machine was left untouched, so /plugin keeps"
    print_warning "working from its last sync. Re-run setup once the above is fixed."
fi

# ── Done ──────────────────────────────────────────────────────────────────
echo
echo -e "${GREEN}"
echo "╔════════════════════════════════════════════════════════════╗"
if [ "${CCB_SKIP_CLAUDE_INSTALL:-0}" = "1" ]; then
    echo "║   Reconfigure Complete!                                    ║"
else
    echo "║   Setup Complete!                                          ║"
fi
echo "╚════════════════════════════════════════════════════════════╝"
echo -e "${NC}"
if [ "${CCB_SKIP_CLAUDE_INSTALL:-0}" = "1" ]; then
    print_success "Configuration updated (Claude Code binary left as-is)"
else
    print_success "All tools installed and configured"
fi
echo
print_status "Next steps:"
echo "  1. Open a NEW terminal (or run: source \"$SHELL_RC\") — required for the claude-gov alias"
echo "  2. Run: claude          (commercial Bedrock)"
echo "  3. Run: claude-gov      (GovCloud Bedrock — needs the new terminal from step 1)"
echo "  4. Run /plugin inside Claude Code to browse the Albedo marketplace"
echo
