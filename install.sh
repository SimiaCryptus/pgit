#!/bin/sh
# pgit installer
#
# Pipe to a shell:
#   curl -fsSL https://raw.githubusercontent.com/SimiaCryptus/pgit/main/install.sh | sh
#
# Or source directly in your current shell (also updates PATH immediately):
#   source <(curl -fsSL https://raw.githubusercontent.com/SimiaCryptus/pgit/main/install.sh)
#
# Environment variables:
#   PGIT_VERSION      Pin a specific release tag (e.g. v0.1.0). Defaults to latest.
#   PGIT_INSTALL_DIR  Installation directory. Defaults to ${XDG_BIN_HOME:-$HOME/.local/bin}.
#   PGIT_REPO         GitHub owner/repo. Defaults to SimiaCryptus/pgit.
#   PGIT_SKIP_VERIFY  Set to 1 to skip SHA-256 checksum verification.
#   PGIT_MODIFY_PATH  Set to 1 to append to shell rc file without prompting,
#                     or 0 to skip modifying shell rc files.
#   PGIT_LOCAL        Set to 1 to force local cargo build, or 0 to force remote download.
#   GITHUB_TOKEN      Optional GitHub token for API fallback requests.

_pg_log() {
    printf '%s\n' "pgit: $*"
}

_pg_err() {
    printf '%s\n' "pgit: error: $*" >&2
}

_pg_have() {
    command -v "$1" >/dev/null 2>&1
}

_pg_usage() {
    cat <<'EOF'
Usage: install.sh [OPTIONS]

Install the latest pgit release from GitHub for this OS and architecture
(or build locally when run inside a pgit checkout).

Options:
  --local               Build and install from the local workspace (auto when run inside repo)
  --remote              Force downloading a prebuilt GitHub release even inside a local checkout
  --version <tag>       Install a specific release tag (e.g. v0.1.0; implies --remote)
  --install-dir <dir>   Target directory for binaries (default: ~/.local/bin)
  --repo <owner/repo>   GitHub repository (default: SimiaCryptus/pgit)
  --skip-verify         Skip SHA-256 checksum verification
  --modify-path         Append install directory to shell rc file without prompting
  --no-modify-path      Do not modify shell rc files or prompt
  -h, --help            Show this help message

Environment variables:
  PGIT_VERSION
  PGIT_INSTALL_DIR
  PGIT_REPO
  PGIT_SKIP_VERIFY
  PGIT_MODIFY_PATH
  PGIT_LOCAL
  GITHUB_TOKEN
EOF
}

_pg_detect_target() {
    _pg_os="$(uname -s 2>/dev/null)" || return 1
    _pg_arch="$(uname -m 2>/dev/null)" || return 1

    if [ "$_pg_os" = "Darwin" ] && [ "$_pg_arch" = "x86_64" ]; then
        if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || printf '0')" = "1" ]; then
            _pg_arch="arm64"
        fi
    fi

    case "$_pg_arch" in
        x86_64|amd64) _pg_arch_norm="x86_64" ;;
        aarch64|arm64) _pg_arch_norm="aarch64" ;;
        *)
            _pg_err "unsupported architecture: ${_pg_arch} (OS: ${_pg_os})"
            return 1
            ;;
    esac

    case "$_pg_os" in
        Linux)
            _pg_target="${_pg_arch_norm}-unknown-linux-gnu"
            _pg_archive_ext="tar.gz"
            _pg_bin_ext=""
            ;;
        Darwin)
            _pg_target="${_pg_arch_norm}-apple-darwin"
            _pg_archive_ext="tar.gz"
            _pg_bin_ext=""
            ;;
        MINGW*|MSYS*|CYGWIN*)
            if [ "$_pg_arch_norm" != "x86_64" ]; then
                _pg_err "unsupported Windows architecture: ${_pg_arch}"
                return 1
            fi
            _pg_target="x86_64-pc-windows-msvc"
            _pg_archive_ext="zip"
            _pg_bin_ext=".exe"
            ;;
        *)
            _pg_err "unsupported operating system: ${_pg_os}"
            return 1
            ;;
    esac
    return 0
}

_pg_download() {
    if _pg_have curl; then
        curl -fsSL --retry 3 "$1" -o "$2"
    elif _pg_have wget; then
        wget -qO "$2" "$1"
    else
        _pg_err "either curl or wget is required to download releases"
        return 1
    fi
}

_pg_resolve_latest_version() {
    _pg_latest_url="https://github.com/${_pg_repo}/releases/latest"
    _pg_tag=""

    if _pg_have curl; then
        _pg_effective="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "$_pg_latest_url" 2>/dev/null || true)"
        case "$_pg_effective" in
            */releases/tag/*)
                _pg_tag="${_pg_effective##*/releases/tag/}"
                _pg_tag="${_pg_tag%%\?*}"
                _pg_tag="${_pg_tag%%#*}"
                ;;
        esac
    fi

    if [ -z "$_pg_tag" ]; then
        _pg_api_url="https://api.github.com/repos/${_pg_repo}/releases/latest"
        _pg_api_json=""
        if _pg_have curl; then
            if [ -n "${GITHUB_TOKEN:-}" ]; then
                _pg_api_json="$(curl -fsSL -H "Authorization: Bearer ${GITHUB_TOKEN}" -H "Accept: application/vnd.github+json" "$_pg_api_url" 2>/dev/null || true)"
            else
                _pg_api_json="$(curl -fsSL -H "Accept: application/vnd.github+json" "$_pg_api_url" 2>/dev/null || true)"
            fi
        elif _pg_have wget; then
            if [ -n "${GITHUB_TOKEN:-}" ]; then
                _pg_api_json="$(wget -qO- --header="Authorization: Bearer ${GITHUB_TOKEN}" --header="Accept: application/vnd.github+json" "$_pg_api_url" 2>/dev/null || true)"
            else
                _pg_api_json="$(wget -qO- --header="Accept: application/vnd.github+json" "$_pg_api_url" 2>/dev/null || true)"
            fi
        else
            _pg_err "either curl or wget is required"
            return 1
        fi
        _pg_tag="$(printf '%s\n' "$_pg_api_json" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    fi

    if [ -z "$_pg_tag" ]; then
        _pg_err "could not determine the latest release for ${_pg_repo}"
        return 1
    fi
    _pg_version="$_pg_tag"
    return 0
}

_pg_sha256() {
    if _pg_have sha256sum; then
        sha256sum "$1" | awk '{print $1}'
    elif _pg_have shasum; then
        shasum -a 256 "$1" | awk '{print $1}'
    elif _pg_have openssl; then
        openssl dgst -sha256 "$1" | awk '{print $NF}'
    else
        return 1
    fi
}

_pg_verify_checksum() {
    _pg_archive_path="$1"
    _pg_archive_name="$2"
    _pg_sums_path="$3"

    if [ "$_pg_skip_verify" = "1" ] || [ ! -f "$_pg_sums_path" ]; then
        return 0
    fi

    _pg_expected="$(awk -v name="$_pg_archive_name" '$2 == name || $2 == "*" name {print $1; exit}' "$_pg_sums_path")"
    if [ -z "$_pg_expected" ]; then
        return 0
    fi

    _pg_actual="$(_pg_sha256 "$_pg_archive_path" 2>/dev/null || true)"
    if [ -z "$_pg_actual" ]; then
        return 0
    fi

    if [ "$_pg_actual" != "$_pg_expected" ]; then
        _pg_err "SHA-256 checksum mismatch for ${_pg_archive_name}"
        return 1
    fi
    _pg_log "verified SHA-256 checksum"
    return 0
}

_pg_extract() {
    case "$_pg_archive_ext" in
        tar.gz) tar -xzf "$1" -C "$2" ;;
        zip)
            if _pg_have unzip; then
                unzip -q "$1" -d "$2"
            elif _pg_have 7z; then
                7z x -y "-o${2}" "$1" >/dev/null
            elif _pg_have tar; then
                tar -xf "$1" -C "$2"
            else
                _pg_err "unzip, 7z, or bsdtar is required to extract $1"
                return 1
            fi
            ;;
        *)
            _pg_err "unsupported archive format: ${_pg_archive_ext}"
            return 1
            ;;
    esac
}

_pg_install_bin() {
    if _pg_have install; then
        install -m 755 "$1" "$2"
    else
        cp "$1" "$2" && chmod 755 "$2"
    fi
}

_pg_configure_path() {
    _pg_norm_dir="$_pg_install_dir"
    while [ "$_pg_norm_dir" != "/" ]; do
        case "$_pg_norm_dir" in
            */) _pg_norm_dir="${_pg_norm_dir%/}" ;;
            *) break ;;
        esac
    done
    _pg_install_dir="$_pg_norm_dir"

    case ":${PATH}:" in
        *":${_pg_install_dir}:"*|*":${_pg_install_dir}/:"*) return 0 ;;
    esac

    PATH="${_pg_install_dir}:${PATH}"
    export PATH

    _pg_shell_name="${SHELL:-}"
    _pg_shell_name="${_pg_shell_name##*/}"
    case "$_pg_shell_name" in
        zsh)
            _pg_rc_file="${ZDOTDIR:-${HOME}}/.zshrc"
            _pg_path_line="export PATH=\"${_pg_install_dir}:\$PATH\""
            ;;
        fish)
            _pg_rc_file="${XDG_CONFIG_HOME:-${HOME}/.config}/fish/config.fish"
            _pg_path_line="set -gx PATH \"${_pg_install_dir}\" \$PATH"
            ;;
        *)
            _pg_rc_file="${HOME}/.bashrc"
            _pg_path_line="export PATH=\"${_pg_install_dir}:\$PATH\""
            ;;
    esac

    if [ -f "$_pg_rc_file" ] && grep -Fq "$_pg_path_line" "$_pg_rc_file" 2>/dev/null; then
        return 0
    fi

    case "$_pg_modify_path" in
        1|yes|true)
            mkdir -p "${_pg_rc_file%/*}" 2>/dev/null || true
            printf '\n# Added by pgit installer\n%s\n' "$_pg_path_line" >> "$_pg_rc_file"
            _pg_log "added ${_pg_install_dir} to ${_pg_rc_file}"
            ;;
        *)
            _pg_log "add ${_pg_install_dir} to PATH: ${_pg_path_line}"
            ;;
    esac
    return 0
}

_pg_cleanup() {
    if [ -n "${_pg_tmpdir:-}" ] && [ -d "${_pg_tmpdir}" ]; then
        rm -rf "$_pg_tmpdir"
    fi
    unset _pg_repo _pg_version _pg_install_dir _pg_skip_verify _pg_modify_path \
        _pg_local_mode _pg_os _pg_arch _pg_arch_norm _pg_target _pg_archive_ext _pg_bin_ext \
        _pg_tmpdir _pg_stage_name _pg_archive_name _pg_base_url _pg_stage_dir \
        _pg_bin _pg_cargo_bin _pg_norm_dir _pg_shell_name _pg_rc_file _pg_path_line \
        2>/dev/null || true
}

pgit_install() {
    _pg_repo="${PGIT_REPO:-SimiaCryptus/pgit}"
    _pg_version="${PGIT_VERSION:-}"
    _pg_install_dir="${PGIT_INSTALL_DIR:-${XDG_BIN_HOME:-${HOME}/.local/bin}}"
    _pg_skip_verify="${PGIT_SKIP_VERIFY:-0}"
    _pg_modify_path="${PGIT_MODIFY_PATH:-}"
    _pg_local_mode="${PGIT_LOCAL:-auto}"
    _pg_tmpdir=""

    while [ $# -gt 0 ]; do
        case "$1" in
            --local) _pg_local_mode="1"; shift ;;
            --remote) _pg_local_mode="0"; shift ;;
            --version) _pg_version="$2"; _pg_local_mode="0"; shift 2 ;;
            --install-dir) _pg_install_dir="$2"; shift 2 ;;
            --repo) _pg_repo="$2"; shift 2 ;;
            --skip-verify) _pg_skip_verify="1"; shift ;;
            --modify-path) _pg_modify_path="1"; shift ;;
            --no-modify-path) _pg_modify_path="0"; shift ;;
            -h|--help) _pg_usage; _pg_cleanup; return 0 ;;
            *) _pg_err "unknown option: $1 (use --help for usage)"; _pg_cleanup; return 1 ;;
        esac
    done

    if ! _pg_detect_target; then
        _pg_cleanup
        return 1
    fi

    if [ "$_pg_local_mode" = "auto" ]; then
        if [ -z "$_pg_version" ] && [ -f "./Cargo.toml" ] && [ -f "./crates/pgit-cli/Cargo.toml" ] && _pg_have cargo; then
            _pg_local_mode="1"
        else
            _pg_local_mode="0"
        fi
    fi

    if [ "$_pg_local_mode" = "1" ]; then
        if ! _pg_have cargo; then
            _pg_err "--local requires cargo in PATH"
            _pg_cleanup
            return 1
        fi
        if [ ! -f "./Cargo.toml" ] || [ ! -f "./crates/pgit-cli/Cargo.toml" ]; then
            _pg_err "--local must be run from the pgit repository root"
            _pg_cleanup
            return 1
        fi
        _pg_log "building local pgit release binary..."
        if ! cargo build --release --bins; then
            _pg_err "cargo build failed"
            _pg_cleanup
            return 1
        fi
        mkdir -p "$_pg_install_dir" || { _pg_cleanup; return 1; }
        _pg_bin="./target/release/pgit${_pg_bin_ext}"
        if ! _pg_install_bin "$_pg_bin" "${_pg_install_dir}/pgit${_pg_bin_ext}"; then
            _pg_err "failed to install pgit${_pg_bin_ext}"
            _pg_cleanup
            return 1
        fi
        _pg_cargo_bin="${CARGO_HOME:-${HOME}/.cargo}/bin"
        if [ "$_pg_cargo_bin" != "$_pg_install_dir" ] && [ -f "${_pg_cargo_bin}/pgit${_pg_bin_ext}" ]; then
            _pg_install_bin "${_pg_install_dir}/pgit${_pg_bin_ext}" "${_pg_cargo_bin}/pgit${_pg_bin_ext}" 2>/dev/null || true
        fi
        _pg_log "installed local build (pgit${_pg_bin_ext}) to ${_pg_install_dir}"
        _pg_configure_path
        _pg_cleanup
        return 0
    fi

    if [ -z "$_pg_version" ]; then
        _pg_log "resolving latest release from ${_pg_repo}..."
        if ! _pg_resolve_latest_version; then
            _pg_cleanup
            return 1
        fi
    else
        case "$_pg_version" in
            v*) ;;
            *) _pg_version="v${_pg_version}" ;;
        esac
    fi

    _pg_stage_name="pgit-${_pg_version}-${_pg_target}"
    _pg_archive_name="${_pg_stage_name}.${_pg_archive_ext}"
    _pg_base_url="${PGIT_DOWNLOAD_BASE_URL:-https://github.com/${_pg_repo}/releases/download/${_pg_version}}"
    _pg_tmpdir="$(mktemp -d 2>/dev/null || mktemp -d -t pgit)" || { _pg_cleanup; return 1; }

    _pg_log "downloading ${_pg_archive_name}..."
    if ! _pg_download "${_pg_base_url}/${_pg_archive_name}" "${_pg_tmpdir}/${_pg_archive_name}"; then
        _pg_err "failed to download ${_pg_base_url}/${_pg_archive_name}"
        _pg_cleanup
        return 1
    fi

    if [ "$_pg_skip_verify" != "1" ]; then
        _pg_download "${_pg_base_url}/SHA256SUMS.txt" "${_pg_tmpdir}/SHA256SUMS.txt" 2>/dev/null || true
        if ! _pg_verify_checksum "${_pg_tmpdir}/${_pg_archive_name}" "$_pg_archive_name" "${_pg_tmpdir}/SHA256SUMS.txt"; then
            _pg_cleanup
            return 1
        fi
    fi

    mkdir -p "${_pg_tmpdir}/extract" "$_pg_install_dir" || { _pg_cleanup; return 1; }
    if ! _pg_extract "${_pg_tmpdir}/${_pg_archive_name}" "${_pg_tmpdir}/extract"; then
        _pg_cleanup
        return 1
    fi

    _pg_stage_dir="${_pg_tmpdir}/extract/${_pg_stage_name}"
    [ -d "$_pg_stage_dir" ] || _pg_stage_dir="${_pg_tmpdir}/extract"

    if ! _pg_install_bin "${_pg_stage_dir}/pgit${_pg_bin_ext}" "${_pg_install_dir}/pgit${_pg_bin_ext}"; then
        _pg_err "failed to install pgit${_pg_bin_ext}"
        _pg_cleanup
        return 1
    fi

    _pg_log "installed ${_pg_version} (pgit${_pg_bin_ext}) to ${_pg_install_dir}"
    _pg_configure_path
    _pg_cleanup
    return 0
}

pgit_install "$@"
