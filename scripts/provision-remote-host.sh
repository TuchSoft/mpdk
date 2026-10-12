#!/usr/bin/env bash
#
# provision-remote-host.sh - prepare a remote Linux machine (Ubuntu) to act as a
# Moodle test farm for the 'moodle' CLI.
#
# Run this ON THE MAC. Everything that touches the target travels over SSH and
# runs non-interactively: ssh uses BatchMode=yes and every privileged command
# uses 'sudo -n', so the script can never sit waiting for a password. Re-running
# it is safe: each step inspects the target first and only acts on what is
# missing or wrong.
#
# Usage:
#   scripts/provision-remote-host.sh [context]        # default: z420
#
# The context comes from contexts.conf (same file the 'run' script reads):
#
#   <name>  [user@]host  [remote-root]
#
# Column 2 is the SSH target, column 3 the remote-root (absolute path of the
# Moodle_versions copy on that machine). The '*' line marks the default context
# of THIS machine. Comments start with '#'.
#
# Environment overrides:
#   MOODLE_CONTEXT      context name - same as the positional argument
#   MOODLE_REMOTE_ROOT  absolute remote-root for the target
#   MOODLE_SSH_KEY      SSH private key (default: ~/.ssh/xeon_z420)
#
set -uo pipefail

PROG="$(basename "$0")"

# ---------------------------------------------------------------- output ----
say()  { printf '%s\n' "  $*"; }
ok()   { printf '%s\n' "  ok: $*"; }
warn() { printf '%s\n' "warning: $*" >&2; }
err()  { printf '%s\n' "  error: $*" >&2; }
die()  { printf '\nFATAL: %s\n' "$*" >&2; exit 1; }

section() { printf '\n=== %s ===\n' "$*"; }

# Print a captured command output verbatim, indented, so nothing is lost.
show_output() {
    if [ -n "${1:-}" ]; then
        printf '%s\n' "$1" | sed 's/^/  | /'
    else
        printf '%s\n' "  | (no output)"
    fi
}

usage() {
    cat <<EOF
Usage: $PROG [context]

Prepare a remote Linux machine as a Moodle test farm for the 'moodle' CLI.
Runs on the Mac, drives the target over SSH, and is idempotent.

  context             Name of a context in contexts.conf (default: z420).

Environment overrides:
  MOODLE_CONTEXT      Same as the positional argument.
  MOODLE_REMOTE_ROOT  Absolute path of the Moodle_versions copy on the target.
  MOODLE_SSH_KEY      SSH private key (default: ~/.ssh/xeon_z420).

Contexts are read from contexts.conf: column 2 is the ssh target, column 3 the
remote-root; the '*' line marks this machine's default context.
EOF
}

# Single-quote a string so it survives a trip through the remote shell.
shq() {
    printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

# ----------------------------------------------------- contexts.conf (read) --
# Same layout rules as the 'run' script: a '*' on the default line shifts the
# columns by one, blank lines and '#' comments are ignored.

# ctx_field <context> <target|root>
ctx_field() {
    local name="$1" col="$2"
    awk -v n="$name" -v col="$col" '
        /^[[:space:]]*(#|$)/ { next }
        {
            if ($1 == "*") { name = $2; target = $3; root = $4 }
            else           { name = $1; target = $2; root = $3 }
            if (name != n) next
            if (col == "target") print target
            else if (col == "root") print root
            exit
        }
    ' "$CONTEXTS_FILE"
}

ctx_names() {
    awk '
        /^[[:space:]]*(#|$)/ { next }
        { if ($1 == "*") print $2; else print $1 }
    ' "$CONTEXTS_FILE" | tr '\n' ' '
}

# --------------------------------------------------------------- SSH plumbing --
# accept-new only ever ADDS an unknown host key (a fresh machine on the LAN); a
# CHANGED key is still refused, which is what we want.
SSH_COMMON=(
    -o BatchMode=yes
    -o ConnectTimeout=10
    -o StrictHostKeyChecking=accept-new
)

ssh_cmd() { ssh "${SSH_COMMON[@]}" -i "$SSH_KEY" "$TARGET" "$1"; }

REMOTE_OUT=""
REMOTE_RC=0

# remote <command string>: run it on the target, capture stdout+stderr together
# in REMOTE_OUT and the exit status in REMOTE_RC.
remote() {
    REMOTE_OUT="$(ssh_cmd "$1" 2>&1)"
    REMOTE_RC=$?
    return 0
}

# The block the human has to run by hand on the target when it has no
# passwordless sudo. Nothing here is executed by this script.
print_sudoers_block() {
    cat <<EOF

  ---------------------------------------------------------------------------
  Run these commands ON THE TARGET ($TARGET), by hand, in a terminal where you
  can type the sudo password. Then start this script again.

    echo '$REMOTE_USER ALL=(ALL) NOPASSWD:ALL' | sudo tee /etc/sudoers.d/010-$REMOTE_USER-nopasswd
    sudo chmod 440 /etc/sudoers.d/010-$REMOTE_USER-nopasswd
    sudo visudo -c

  'visudo -c' must print 'parsed OK'; if it does not, remove the file before
  closing the shell (an invalid sudoers file locks sudo out):

    sudo rm -f /etc/sudoers.d/010-$REMOTE_USER-nopasswd
  ---------------------------------------------------------------------------
EOF
}

# ------------------------------------------------------------------- steps ----

# 1/9 - preflight: config, ssh reachable, passwordless sudo available.
preflight() {
    section "1/9 preflight"

    [ -f "$CONTEXTS_FILE" ] || die "No $CONTEXTS_FILE. This script must be run from the repository that holds it."

    case " $(ctx_names) " in
        *" $CONTEXT "*) ;;
        *) die "Unknown context '$CONTEXT' in $CONTEXTS_FILE. Known contexts: $(ctx_names)" ;;
    esac

    TARGET="$(ctx_field "$CONTEXT" target)"
    [ -n "$TARGET" ] || die "Context '$CONTEXT' has no ssh target in $CONTEXTS_FILE (column 2). This script provisions a REMOTE machine: it needs a '[user@]host' there."
    case "$TARGET" in
        "" | 127.0.0.1 | localhost | ::1) die "Context '$CONTEXT' points at this machine ('$TARGET'). This script provisions a remote machine." ;;
    esac

    REMOTE_ROOT="${MOODLE_REMOTE_ROOT:-$(ctx_field "$CONTEXT" root)}"
    case "$REMOTE_ROOT" in
        "") die "Context '$CONTEXT' has no remote-root in $CONTEXTS_FILE (column 3). Add the absolute path of the Moodle_versions copy on that machine, or set MOODLE_REMOTE_ROOT=/absolute/path." ;;
        /*) ;;
        *) die "remote-root must be an absolute path, got '$REMOTE_ROOT'. Fix column 3 of '$CONTEXT' in $CONTEXTS_FILE or set MOODLE_REMOTE_ROOT=/absolute/path." ;;
    esac

    SSH_KEY="${MOODLE_SSH_KEY:-$HOME/.ssh/xeon_z420}"
    case "$SSH_KEY" in
        "~")   SSH_KEY="$HOME" ;;
        "~/"*) SSH_KEY="$HOME/${SSH_KEY#\~/}" ;;
    esac
    [ -r "$SSH_KEY" ] || die "SSH key not readable: $SSH_KEY. Point MOODLE_SSH_KEY at the private key (the .pub is not an identity): MOODLE_SSH_KEY=/path/to/key $PROG $CONTEXT"

    for tool in ssh rsync curl; do
        command -v "$tool" >/dev/null 2>&1 || die "'$tool' is not on PATH on this Mac; install it and re-run."
    done

    if [ "$TARGET" != "${TARGET#*@}" ]; then
        REMOTE_USER="${TARGET%@*}"
    else
        remote 'id -un'
        if [ "$REMOTE_RC" -ne 0 ] || [ -z "$REMOTE_OUT" ]; then
            show_output "$REMOTE_OUT"
            die "Cannot determine the login user on '$TARGET' (the ssh target has no 'user@' part and 'id -un' failed). Write it explicitly in $CONTEXTS_FILE, e.g. 'mattia@host'."
        fi
        REMOTE_USER="$REMOTE_OUT"
    fi

    say "context      : $CONTEXT"
    say "ssh target   : $TARGET"
    say "remote user  : $REMOTE_USER"
    say "remote root  : $REMOTE_ROOT"
    say "ssh key      : $SSH_KEY"
    say "local source : $REPO_ROOT"

    if ! ssh_cmd true; then
        die "Cannot reach '$TARGET' over SSH with $SSH_KEY.
  - is the machine on and is sshd listening?  ssh -i $SSH_KEY $TARGET 'uname -a'
  - is the public key in ~/.ssh/authorized_keys over there?  ssh-copy-id -i ${SSH_KEY}.pub $TARGET"
    fi
    ok "SSH to $TARGET works with $SSH_KEY"

    if ! ssh_cmd 'sudo -n true'; then
        print_sudoers_block
        die "$TARGET has no passwordless sudo, so the non-interactive commands of this script cannot work. Run the commands above on the target, then re-run this script."
    fi
    ok "passwordless sudo works on $TARGET"
}

# 2/9 - refresh the package lists.
step_apt_update() {
    section "2/9 apt-get update on $TARGET"
    remote 'sudo -n env DEBIAN_FRONTEND=noninteractive apt-get update'
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "apt-get update failed on $TARGET. Its output, verbatim:"
        show_output "$REMOTE_OUT"
        die "apt-get update must succeed before anything is installed (a broken sources.list or no network). Check on the target: sudo -n apt-get update"
    fi
    ok "package lists refreshed"
}

# 3/9 - git and rsync, needed by 'run init' and by the copy in step 7.
step_base_packages() {
    section "3/9 git and rsync"
    local missing=""
    remote 'command -v git >/dev/null 2>&1'
    [ "$REMOTE_RC" -eq 0 ] || missing="git"
    remote 'command -v rsync >/dev/null 2>&1'
    [ "$REMOTE_RC" -eq 0 ] || missing="$missing rsync"

    if [ -z "$missing" ]; then
        ok "git and rsync are already installed"
        return 0
    fi

    say "installing:$missing"
    remote "sudo -n env DEBIAN_FRONTEND=noninteractive apt-get install -y $missing"
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "apt-get install -y$missing failed. Its output, verbatim:"
        show_output "$REMOTE_OUT"
        die "Install the base packages by hand: sudo -n apt-get install -y$missing"
    fi

    for pkg in $missing; do
        remote "command -v $pkg >/dev/null 2>&1"
        [ "$REMOTE_RC" -eq 0 ] || die "'$pkg' is still not on PATH after the install. Check: dpkg -l $pkg"
    done
    ok "installed:$missing"
}

# 4/9 - the snap 'docker' package must go: it hijacks /snap/bin/docker and
# fights with the distro repository.
step_remove_snap_docker() {
    section "4/9 snap docker (if present)"
    remote 'command -v snap >/dev/null 2>&1 && snap list docker >/dev/null 2>&1'
    if [ "$REMOTE_RC" -ne 0 ]; then
        ok "no snap 'docker' package installed - nothing to do"
        return 0
    fi

    say "snap 'docker' found: removing it (it would shadow the Docker CE binary)"
    remote 'sudo -n snap remove docker'
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "snap remove docker failed. Its output, verbatim:"
        show_output "$REMOTE_OUT"
        die "Remove it by hand on the target: sudo -n snap remove docker"
    fi

    remote 'snap list docker >/dev/null 2>&1'
    [ "$REMOTE_RC" -ne 0 ] || die "snap 'docker' is still installed after the removal. Check: snap list docker"
    ok "snap 'docker' removed"
}

# 5/9 - Docker CE from the official repository (key + apt source + install).
step_docker_ce() {
    section "5/9 Docker CE from the official repository"

    remote 'cat /etc/os-release'
    [ "$REMOTE_RC" -eq 0 ] || die "Cannot read /etc/os-release on $TARGET."
    DISTRO_ID="$(printf '%s\n' "$REMOTE_OUT" | awk -F= '$1 == "ID" { gsub(/"/, "", $2); print $2; exit }')"
    CODENAME="$(printf '%s\n' "$REMOTE_OUT" | awk -F= '$1 == "VERSION_CODENAME" { gsub(/"/, "", $2); print $2; exit }')"
    PRETTY="$(printf '%s\n' "$REMOTE_OUT" | awk -F= '$1 == "PRETTY_NAME" { gsub(/"/, "", $2); print $2; exit }')"
    say "target distro: ${PRETTY:-unknown} (ID=$DISTRO_ID, VERSION_CODENAME=$CODENAME)"

    [ -n "$DISTRO_ID" ] || die "Cannot determine ID from /etc/os-release on $TARGET."
    [ -n "$CODENAME" ] || die "Cannot determine VERSION_CODENAME from /etc/os-release on $TARGET: the repository suite cannot be guessed."

    REPO_URL="https://download.docker.com/linux/$DISTRO_ID"
    if [ "$DISTRO_ID" != "ubuntu" ]; then
        die "The target reports ID=$DISTRO_ID, but this script configures the Ubuntu repository ($REPO_URL). On Debian the same steps work with https://download.docker.com/linux/debian - adapt the repository URL before running this on a non-Ubuntu machine."
    fi

    say "checking that the suite '$CODENAME' exists in $REPO_URL ..."
    CURL_ERR="$(curl -fsS -o /dev/null "$REPO_URL/dists/$CODENAME/Release" 2>&1)"
    if [ $? -ne 0 ]; then
        err "curl said: $CURL_ERR"
        die "The suite '$CODENAME' (VERSION_CODENAME on $TARGET) is not published in $REPO_URL/dists/, so 'apt-get install docker-ce' could not work.
  - list the suites the repository actually carries: curl -fsS $REPO_URL/dists/ | grep -o 'href=\"[^\"]*\"'
  - if this is just a network problem, re-run this script."
    fi
    ok "suite '$CODENAME' is available in the Docker repository"

    say "installing the repository signing key in /etc/apt/keyrings/docker.asc"
    remote 'sudo -n install -m 0755 -d /etc/apt/keyrings'
    [ "$REMOTE_RC" -eq 0 ] || { show_output "$REMOTE_OUT"; die "Cannot create /etc/apt/keyrings on $TARGET."; }

    KEY_BLOB="$(curl -fsSL "$REPO_URL/gpg" 2>/dev/null)"
    case "$KEY_BLOB" in
        *"BEGIN PGP PUBLIC KEY BLOCK"*) ;;
        *) die "Could not fetch the Docker GPG key from $REPO_URL/gpg (no network on this Mac, or the URL moved)." ;;
    esac
    if ! printf '%s\n' "$KEY_BLOB" | ssh_cmd 'sudo -n tee /etc/apt/keyrings/docker.asc >/dev/null'; then
        die "Could not write /etc/apt/keyrings/docker.asc on $TARGET."
    fi
    remote 'sudo -n chmod a+r /etc/apt/keyrings/docker.asc'
    [ "$REMOTE_RC" -eq 0 ] || { show_output "$REMOTE_OUT"; die "Could not chmod /etc/apt/keyrings/docker.asc on $TARGET."; }
    ok "signing key in place"

    remote 'dpkg --print-architecture'
    [ "$REMOTE_RC" -eq 0 ] && [ -n "$REMOTE_OUT" ] || die "Cannot determine the target architecture (dpkg --print-architecture)."
    ARCH="$REMOTE_OUT"

    DOCKER_LIST="deb [arch=$ARCH signed-by=/etc/apt/keyrings/docker.asc] $REPO_URL $CODENAME stable"
    if ! printf '%s\n' "$DOCKER_LIST" | ssh_cmd 'sudo -n tee /etc/apt/sources.list.d/docker.list >/dev/null'; then
        die "Could not write /etc/apt/sources.list.d/docker.list on $TARGET."
    fi
    say "wrote /etc/apt/sources.list.d/docker.list:"
    say "  $DOCKER_LIST"

    say "apt-get update (the new repository has to be indexed before installing)"
    remote 'sudo -n env DEBIAN_FRONTEND=noninteractive apt-get update'
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "apt-get update failed after adding the Docker repository. Its output, verbatim:"
        show_output "$REMOTE_OUT"
        die "Fix the repository problem above, then re-run this script."
    fi

    say "installing docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin"
    say "(a few hundred MB: this is the slow step)"
    remote 'sudo -n env DEBIAN_FRONTEND=noninteractive apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin'
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "apt-get install failed. Its output, verbatim:"
        show_output "$REMOTE_OUT"
        die "Docker CE is not installed.
  - if apt complains about a conflict with docker.io (or another Docker package), remove it first:
      ssh -i $SSH_KEY $TARGET 'sudo -n apt-get remove -y docker.io'
  - then re-run this script."
    fi
    ok "Docker CE installed"
}

# 6/9 - the docker group and a running daemon. This must happen BEFORE the final
# checks: a new group membership only shows up in a new SSH session, and every
# 'ssh host cmd' is one.
step_docker_group() {
    section "6/9 docker group and daemon"

    remote "sudo -n usermod -aG docker $(shq "$REMOTE_USER")"
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "usermod failed. Its output, verbatim:"
        show_output "$REMOTE_OUT"
        die "Add the user by hand on the target: sudo -n usermod -aG docker $REMOTE_USER"
    fi
    ok "user $REMOTE_USER is in the docker group (re-running is harmless)"

    remote 'systemctl is-active docker'
    if [ "$REMOTE_OUT" != "active" ]; then
        say "dockerd is '$REMOTE_OUT', enabling and starting it"
        remote 'sudo -n systemctl enable --now docker'
        if [ "$REMOTE_RC" -ne 0 ]; then
            show_output "$REMOTE_OUT"
            die "Cannot start dockerd on $TARGET. Look at: sudo -n systemctl status docker  /  sudo -n journalctl -u docker -n 50"
        fi
    fi

    remote 'systemctl is-active docker'
    [ "$REMOTE_OUT" = "active" ] || die "dockerd is not active on $TARGET (systemctl is-active docker -> '$REMOTE_OUT'). Look at: sudo -n journalctl -u docker -n 50"
    ok "dockerd is active"
}

# 7/9 - copy this repository to the target's remote-root.
step_rsync_repo() {
    section "7/9 rsync $REPO_ROOT -> $REMOTE_ROOT"

    remote "mkdir -p $(shq "$REMOTE_ROOT")"
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "mkdir -p $REMOTE_ROOT failed. Its output, verbatim:"
        show_output "$REMOTE_OUT"
        die "Create the directory by hand on the target, or point MOODLE_REMOTE_ROOT at a path $REMOTE_USER can write."
    fi
    ok "$REMOTE_ROOT exists on the target"

    say "measuring the source (zip/ ~920 MB + versions/ ~3.2 GB, ~4.8 GB in total)"
    SRC_KB="$(du -sk "$REPO_ROOT" 2>/dev/null | awk '{ print $1 }')"
    remote "df -Pk $(shq "$REMOTE_ROOT") | awk 'NR==2 { print \$4 }'"
    FREE_KB="$REMOTE_OUT"
    case "${SRC_KB:-}" in ''|*[!0-9]*) SRC_KB=0 ;; esac
    case "${FREE_KB:-}" in ''|*[!0-9]*) FREE_KB=0 ;; esac

    if [ "$FREE_KB" -gt 0 ] && [ "$SRC_KB" -gt 0 ]; then
        FREE_MB=$((FREE_KB / 1024))
        SRC_MB=$((SRC_KB / 1024))
        say "free on target: ${FREE_MB} MB - source: ${SRC_MB} MB"
        if [ "$FREE_KB" -lt "$SRC_KB" ]; then
            die "Not enough free space on $TARGET under $REMOTE_ROOT (${FREE_MB} MB free, ~${SRC_MB} MB to copy). Free some space, then re-run."
        fi
    else
        warn "could not compare free space vs source size; going on"
    fi

    # The trailing slashes matter: the source CONTENTS land in $REMOTE_ROOT, and
    # --delete-after therefore only ever prunes inside $REMOTE_ROOT. A missing
    # trailing slash on the destination would put the tree in the home directory
    # and could delete files there.
    #
    # zip/ and versions/ are NOT excluded on purpose (the target has room for
    # them and 'run init' needs zip/). 'instances/' is excluded and rsync also
    # protects excluded paths from deletion, so instances already living on the
    # target survive a re-run.
    KEY_Q="$(printf '%q' "$SSH_KEY")"
    RSYNC_SSH="ssh ${SSH_COMMON[*]} -i $KEY_Q"

    say "copying (silent on purpose: -a --delete-after over ~4.8 GB takes a few minutes)"
    if ! rsync -a --delete-after \
            --exclude 'instances/' \
            --exclude '.tools/' \
            --exclude '.DS_Store' \
            --exclude 'contexts.conf' \
            --exclude 'devices.conf' \
            -e "$RSYNC_SSH" \
            "$REPO_ROOT/" "$TARGET:$REMOTE_ROOT/"; then
        die "rsync failed.
  - check the space on the target: ssh -i $SSH_KEY $TARGET 'df -h $(dirname $REMOTE_ROOT)'
  - check you can write there:     ssh -i $SSH_KEY $TARGET 'test -w $REMOTE_ROOT && echo writable'
  - re-run this script: it restarts from the top and is idempotent."
    fi
    ok "repository copied into $REMOTE_ROOT (files not in the source were pruned inside it only)"
}

# 8/9 - initialise the copy on the target: submodules, unzip of zip/ into
# versions/, and the host-side permissions the containers need to write in it
# (that is what makes the tree usable by the moodle CLI).
step_run_init() {
    section "8/9 initialise the target (submodules, zip, host permissions)"
    say "running: cd $REMOTE_ROOT && ./run init"
    say "(git submodules + unzip of zip/ into versions/: a few minutes; output follows)"
    if ! ssh_cmd "cd $(shq "$REMOTE_ROOT") && ./run init"; then
        die "'./run init' failed on $TARGET (its output is above).
  - git is required for the submodules (installed in step 3)
  - if git complains about 'dubious ownership': ssh -i $SSH_KEY $TARGET 'git config --global --add safe.directory $REMOTE_ROOT'
  - re-run this script: it is idempotent and will retry the same step."
    fi
    ok "./run init completed"

    # Docker Desktop on the Mac hides this one: it maps file ownership
    # (fakeowner), so a container UID can write into a bind mount owned by the
    # desktop user. On Linux there is no such mapping: www-data (uid 33) cannot
    # write into a tree owned by the login user, and the first 'up' dies with
    #   /var/www/html/vendor does not exist and could not be created
    # Share the www-data group, setgid the directories, and give them a default
    # ACL so files created inside stay group-writable for both sides.
    say "host permissions for the bind-mounted Moodle tree (Linux has no fakeowner)"

    remote "id -nG $SSH_USER | grep -qw www-data"
    if [ "$REMOTE_RC" -ne 0 ]; then
        remote "sudo -n usermod -aG www-data $SSH_USER"
        [ "$REMOTE_RC" -eq 0 ] || die "Could not add $SSH_USER to the www-data group on $TARGET."
        ok "$SSH_USER added to the www-data group (effective from the next login)"
    else
        ok "$SSH_USER is already in the www-data group"
    fi

    remote "command -v setfacl >/dev/null 2>&1"
    if [ "$REMOTE_RC" -ne 0 ]; then
        remote "sudo -n env DEBIAN_FRONTEND=noninteractive apt-get install -y acl"
        [ "$REMOTE_RC" -eq 0 ] || die "Could not install the 'acl' package on $TARGET; it provides the default ACL the containers need."
    fi

    local tree="$REMOTE_ROOT/instances"
    remote "sudo -n mkdir -p $(shq "$tree") && sudo -n chgrp -R www-data $(shq "$tree") && sudo -n find $(shq "$tree") -type d -exec chmod 2775 {} + && sudo -n find $(shq "$tree") -type f -exec chmod 664 {} + && sudo -n setfacl -R -m g::rwx -m d:g::rwx -m d:o::rx $(shq "$tree")"
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "the permission fix failed. Its output, verbatim:"
        show_output "$REMOTE_OUT"
        die "Run this by hand on $TARGET:
  sudo chgrp -R www-data $REMOTE_ROOT/instances
  sudo find $REMOTE_ROOT/instances -type d -exec chmod 2775 {} +
  sudo find $REMOTE_ROOT/instances -type f -exec chmod 664 {} +
  sudo setfacl -R -m g::rwx -m d:g::rwx -m d:o::rx $REMOTE_ROOT/instances"
    fi
    ok "instances/ is group-writable for www-data, with a default ACL"
}


# 9/9 - every check below can fail and fails the script.
step_final_checks() {
    section "9/9 final checks on $TARGET"
    local failed=0

    # 1. docker responds at all.
    remote 'docker --version'
    if [ "$REMOTE_RC" -eq 0 ]; then ok "docker --version -> $REMOTE_OUT"; else
        err "docker --version failed"
        show_output "$REMOTE_OUT"
        failed=$((failed + 1))
    fi

    # 2. the binary must be the CE one, never the snap wrapper.
    remote 'command -v docker'
    DOCKER_PATH="$REMOTE_OUT"
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "'docker' is not on PATH in a non-interactive SSH session"
        failed=$((failed + 1))
    elif [ "$DOCKER_PATH" = "/snap/bin/docker" ]; then
        err "'docker' resolves to the snap wrapper ($DOCKER_PATH); the snap package must be gone: ssh -i $SSH_KEY $TARGET 'sudo -n snap remove docker'"
        failed=$((failed + 1))
    elif [ "$DOCKER_PATH" = "/usr/bin/docker" ]; then
        ok "docker resolves to $DOCKER_PATH (not /snap/bin/docker)"
    else
        err "'docker' resolves to $DOCKER_PATH, expected /usr/bin/docker (Docker CE)"
        failed=$((failed + 1))
    fi

    # 3. group membership (a fresh SSH session, so usermod has taken effect).
    remote "id -nG $(shq "$REMOTE_USER")"
    case " $REMOTE_OUT " in
        *" docker "*)
            ok "'$REMOTE_USER' is in the docker group ($REMOTE_OUT)" ;;
        *)
            err "'$REMOTE_USER' is not in the docker group (id -nG: $REMOTE_OUT).
       On the target: sudo -n usermod -aG docker $REMOTE_USER - then reconnect (the group only applies to a new login)."
            failed=$((failed + 1)) ;;
    esac

    # 4. docker works without sudo.
    remote 'docker info >/dev/null 2>&1'
    if [ "$REMOTE_RC" -eq 0 ]; then
        remote "docker info --format '{{.ServerVersion}}'"
        ok "docker info works without sudo (server version $REMOTE_OUT)"
    else
        remote 'docker info 2>&1 | tail -n 8'
        err "docker info failed without sudo (permissions or daemon down):"
        show_output "$REMOTE_OUT"
        failed=$((failed + 1))
    fi

    # 5. a container really runs.
    remote 'docker run --rm hello-world'
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "docker run --rm hello-world failed"
        show_output "$REMOTE_OUT"
        failed=$((failed + 1))
    elif printf '%s' "$REMOTE_OUT" | grep -q 'Hello from Docker'; then
        ok "docker run --rm hello-world -> 'Hello from Docker!'"
    else
        err "docker run --rm hello-world did not print the expected greeting"
        show_output "$REMOTE_OUT"
        failed=$((failed + 1))
    fi

    # 6. the run script is there and executable.
    remote "test -x $(shq "$REMOTE_ROOT/run")"
    if [ "$REMOTE_RC" -eq 0 ]; then
        ok "$REMOTE_ROOT/run exists and is executable"
    else
        err "$REMOTE_ROOT/run is missing or not executable (was the rsync in step 7 complete?)"
        failed=$((failed + 1))
    fi

    # 7. the CLI answers for this context.
    remote "cd $(shq "$REMOTE_ROOT") && MOODLE_UNATTENDED=1 ./run _ctxenv"
    if [ "$REMOTE_RC" -ne 0 ]; then
        err "'MOODLE_UNATTENDED=1 ./run _ctxenv' failed in $REMOTE_ROOT"
        show_output "$REMOTE_OUT"
        failed=$((failed + 1))
    elif printf '%s' "$REMOTE_OUT" | grep -q '^MOODLE_CONTEXT=.' &&
         printf '%s' "$REMOTE_OUT" | grep -q '^UNATTENDED=1$'; then
        ok "./run _ctxenv answers sensibly:"
        show_output "$REMOTE_OUT"
    else
        err "./run _ctxenv answered in an unexpected shape (missing MOODLE_CONTEXT=<name> or UNATTENDED=1):"
        show_output "$REMOTE_OUT"
        failed=$((failed + 1))
    fi

    if [ "$failed" -ne 0 ]; then
        printf '\nFATAL: %d final check(s) failed on %s. Nothing is usable for the moodle CLI yet.\n' "$failed" "$TARGET" >&2
        exit 1
    fi
    printf '\nAll final checks passed: %s is ready as a remote moodle context (%s:%s).\n' "$TARGET" "$CONTEXT" "$REMOTE_ROOT"
    printf 'From the Mac:  moodle --docker-context %s ls\n' "$CONTEXT"
}

# ------------------------------------------------------------------ main -----
main() {
    case "${1:-}" in
        -h|--help|help)
            usage
            exit 0
            ;;
    esac
    [ "$#" -le 1 ] || die "Too many arguments: $*. Usage: $PROG [context]"

    CONTEXT="${1:-}"
    [ -n "$CONTEXT" ] || CONTEXT="${MOODLE_CONTEXT:-z420}"

    # Resolved once, so the copy sent to the target is always this checkout.
    SCRIPT_DIR="$(cd "$(dirname "$0")" >/dev/null 2>&1 && pwd -P)" ||
        die "Cannot resolve the directory of $0."
    REPO_ROOT="$(cd "$SCRIPT_DIR/.." >/dev/null 2>&1 && pwd -P)" ||
        die "Cannot resolve the repository root above $SCRIPT_DIR."
    CONTEXTS_FILE="$REPO_ROOT/contexts.conf"

    preflight
    step_apt_update
    step_base_packages
    step_remove_snap_docker
    step_docker_ce
    step_docker_group
    step_rsync_repo
    step_run_init
    step_final_checks
}

main "$@"

