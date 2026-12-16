#!/usr/bin/env bash
# Prime Agent with Albedo Bedrock, Apple Silicon macOS and x86_64/arm64 Linux. Safe to re-run.
#
# Installs what Prime Agent needs and nothing else: AWS CLI v2 (per user, no
# sudo), the two Bedrock SSO profiles, then the Albedo Prime Agent installer.
# The installer lives in a private S3 bucket, so the CLI and the commercial
# profile have to exist before it can be fetched.
set -euo pipefail

SOURCE_URL="https://raw.githubusercontent.com/Albedo-Space-Corp/claude_code/refs/heads/main"
FEED_S3="s3://prime-agent-releases-prod-it01-188343044386"
FEED_PROFILE="prod-it01-bedrock"
FEED_REGION="us-west-2"
SETUP_TMP=$(mktemp -d)
trap 'rm -rf "$SETUP_TMP"' EXIT

# sudo closes the descriptor used by bash <(curl ...). Re-exec from a file.
if [[ "${BASH_SOURCE[0]}" == /dev/fd/* || "${BASH_SOURCE[0]}" == /proc/self/fd/* ]]; then
    curl -fsSL "$SOURCE_URL/setup_prime_agent.sh" -o "$SETUP_TMP/setup_prime_agent.sh"
    bash "$SETUP_TMP/setup_prime_agent.sh" "$@"
    exit
fi

fail() { printf 'error: %s\n' "$1" >&2; exit 1; }

echo "Setting up Prime Agent with Albedo Bedrock..."
LOCAL_BIN="$HOME/.local/bin"
mkdir -p "$LOCAL_BIN"
export PATH="$LOCAL_BIN:$PATH"
export AWS_PAGER=""

OS=$(uname -s)
ARCH=$(uname -m)
case "$OS" in
    Darwin)
        [[ "$ARCH" == arm64 ]] || fail "Prime Agent supports Apple Silicon Macs only."
        ;;
    Linux)
        case "$ARCH" in
            x86_64|aarch64|arm64) ;;
            *) fail "Prime Agent supports x86_64 and arm64 Linux only." ;;
        esac
        ;;
    *) fail "Prime Agent supports macOS and Linux only. On Windows, use Claude Desktop." ;;
esac

# sso-session profiles need AWS CLI 2.9+. A missing or older CLI gets a per-user
# v2 install under ~/.local, which ~/.local/bin on PATH puts ahead of any system copy.
aws_cli_ok() {
    command -v aws >/dev/null 2>&1 || return 1
    local version major minor
    version=$(aws --version 2>&1 | sed -n 's#^aws-cli/\([0-9][0-9]*\.[0-9][0-9]*\).*#\1#p')
    major=${version%%.*}
    minor=${version#*.}
    [[ -n "$version" ]] && { (( major > 2 )) || (( major == 2 && minor >= 9 )); }
}

if aws_cli_ok; then
    echo "AWS CLI found: $(aws --version 2>&1)"
else
    echo "Installing AWS CLI v2 for this user..."
    if [[ "$OS" == Darwin ]]; then
        curl -fsSL https://awscli.amazonaws.com/AWSCLIV2.pkg -o "$SETUP_TMP/aws.pkg"
        # customLocation is the parent directory; the package adds aws-cli/ under it.
        cat > "$SETUP_TMP/choices.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<array>
  <dict>
    <key>choiceAttribute</key><string>customLocation</string>
    <key>attributeSetting</key><string>$HOME/.local</string>
    <key>choiceIdentifier</key><string>default</string>
  </dict>
</array>
</plist>
EOF
        installer -pkg "$SETUP_TMP/aws.pkg" -target CurrentUserHomeDirectory \
            -applyChoiceChangesXML "$SETUP_TMP/choices.xml"
        ln -sf "$HOME/.local/aws-cli/aws" "$LOCAL_BIN/aws"
        ln -sf "$HOME/.local/aws-cli/aws_completer" "$LOCAL_BIN/aws_completer"
    else
        if ! command -v unzip >/dev/null 2>&1; then
            command -v apt-get >/dev/null 2>&1 || fail "unzip is required. Install it, then rerun setup."
            sudo apt-get update -y
            sudo apt-get install -y unzip
        fi
        case "$ARCH" in x86_64) AWS_ARCH=x86_64 ;; *) AWS_ARCH=aarch64 ;; esac
        curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-$AWS_ARCH.zip" -o "$SETUP_TMP/aws.zip"
        unzip -q "$SETUP_TMP/aws.zip" -d "$SETUP_TMP"
        "$SETUP_TMP/aws/install" --update -i "$HOME/.local/aws-cli" -b "$LOCAL_BIN"
    fi
    hash -r
    aws_cli_ok || fail "AWS CLI install did not produce a working aws 2.9+."
    echo "AWS CLI installed: $(aws --version 2>&1)"
fi

# The canonical Bedrock blocks replace any section with the same name and sit at
# the top of the file. Every other section is kept verbatim. The file is only
# rewritten, with a backup, when the result differs from what is there.
AWS_CONFIG="${AWS_CONFIG_FILE:-$HOME/.aws/config}"
mkdir -p "$(dirname "$AWS_CONFIG")"
CANONICAL_BLOCK="[sso-session albedo-commercial]
sso_start_url = https://albedo.awsapps.com/start
sso_region = us-west-2
sso_registration_scopes = sso:account:access

[profile prod-it01-bedrock]
sso_session = albedo-commercial
sso_account_id = 188343044386
sso_role_name = AlbedoBedrockUsers
region = us-west-2
output = json

[sso-session albedo-gc]
sso_start_url = https://start.us-gov-home.awsapps.com/directory/albedo-gc
sso_region = us-gov-west-1
sso_registration_scopes = sso:account:access

[profile gc-prod-it01-bedrock]
sso_session = albedo-gc
sso_account_id = 479469912381
sso_role_name = AlbedoBedrockUsers
region = us-gov-west-1
output = json"

REMAINDER=""
if [[ -f "$AWS_CONFIG" ]]; then
    REMAINDER=$(awk '
        /^\[/ {
            if ($0 ~ /^\[(profile[[:space:]]+(prod-it01-bedrock|gc-prod-it01-bedrock)|sso-session[[:space:]]+(albedo-commercial|albedo-gc))\][[:space:]]*$/) { skip=1; next }
            skip=0
        }
        !skip
    ' "$AWS_CONFIG")
fi
{
    printf '%s\n\n' "$CANONICAL_BLOCK"
    printf '%s\n' "$REMAINDER"
} | cat -s > "$SETUP_TMP/aws-config"
if [[ -f "$AWS_CONFIG" ]] && cmp -s "$SETUP_TMP/aws-config" "$AWS_CONFIG"; then
    echo "AWS profiles already configured."
else
    if [[ -f "$AWS_CONFIG" ]]; then
        BACKUP="$AWS_CONFIG.bak.$(date +%Y%m%d_%H%M%S)"
        cp "$AWS_CONFIG" "$BACKUP"
        echo "Backed up $AWS_CONFIG to $BACKUP"
    fi
    cp "$SETUP_TMP/aws-config" "$AWS_CONFIG"
    echo "AWS profiles written: prod-it01-bedrock, gc-prod-it01-bedrock."
fi

# macOS terminals start login shells, and login bash reads only the first of
# these login files that exists. Non-login bash still reads ~/.bashrc, so macOS
# bash gets the PATH line in both.
RC_FILES=("$HOME/.bashrc")
if [[ "${SHELL:-}" == */zsh ]]; then
    RC_FILES=("$HOME/.zshrc")
elif [[ "$OS" == Darwin ]]; then
    login_rc="$HOME/.bash_profile"
    for login_file in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
        if [[ -f "$login_file" ]]; then login_rc="$login_file"; break; fi
    done
    RC_FILES+=("$login_rc")
fi
# shellcheck disable=SC2016 # Expand in the user's future shell, not during setup.
PATH_LINE='export PATH="$HOME/.local/bin:$PATH"'
for rc in "${RC_FILES[@]}"; do
    if ! grep -qF "$PATH_LINE" "$rc" 2>/dev/null; then
        printf '\n%s\n' "$PATH_LINE" >> "$rc"
    fi
done

if ! aws sts get-caller-identity --profile "$FEED_PROFILE" --region "$FEED_REGION" >/dev/null 2>&1; then
    echo "Signing in to AWS. A browser opens; sign in with your Albedo account and approve."
    aws sso login --profile "$FEED_PROFILE" || fail "AWS sign-in failed. Ask James Folkert for Bedrock access."
fi

aws s3 cp "$FEED_S3/install" "$SETUP_TMP/install" \
    --profile "$FEED_PROFILE" --region "$FEED_REGION" --only-show-errors ||
    fail "could not download the Prime Agent installer. Ask James Folkert for Bedrock access."
sh "$SETUP_TMP/install"

echo "Setup complete. Open a new terminal and run prime-agent."
