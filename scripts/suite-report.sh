#!/bin/bash

# ============================================================================
# suite-report.sh - one report out of the JUnit files a suite run left behind.
#
#   bash scripts/suite-report.sh [options]
#
# Why this exists. `suite-run.sh` cuts a suite over several instances, and every
# part writes its own JUnit - one per run site - inside its container. What is
# missing is the one report: to know whether instance X came out clean, a reader
# has to open as many XML files as there are slots, spread over as many
# directories as there are instances, and do the arithmetic in their head.
#
# This closes that step: the instances' JUnit in, one report out.
#
# Shape of the report: **one row per instance**, named after the instance, with
# all its slots' totals under it. That is a recipe for IssueReporter (a library
# of ours: bin/console convert --config): the root is the suite and the date, one
# *group* node per instance, one *file leaf* per JUnit file inside it.
#
# The one thing this script refuses to do quietly: an instance that produced no
# artifacts is **named as such** in the report instead of being dropped. A report
# that says nothing about a silent instance reads as if that instance had passed,
# and that is exactly the failure this step exists to prevent (rule R12).
#
# Where the artifacts come from. Two sources, because they are two different
# situations, not two tastes:
#
#   --collect DIR   a directory a run already wrote with 'suite run --collect'
#                   (on this machine, or on a node with --node: it is pulled
#                   down with tar over ssh, the transport this project uses
#                   everywhere - rsync is not guaranteed to exist on either side);
#   (no --collect)  the artifacts are still only inside the containers: each
#                   instance's container is asked for its own /var/www/behatresults
#                   with 'docker cp <container>:<dir> -', one transfer per
#                   instance, straight into a pipe. Nothing is written on the
#                   node, and no temporary file is made over there.
#
# How the conversion runs, and why it is decided here and not assumed. The
# library is PHP. This machine may have a php of its own (most do) or it may not:
# so the report is built with the **native php when there is one** that can do
# the job, and with a container of ours (--image, default tuchsoft/moodle-base:8.4)
# when there is not. Nothing here requires a particular machine - the command
# runs where the report is meant to be written, and writes it there.
#
# Nothing is left behind: the container (when there is one) is removed, the
# scratch directory is removed by a trap, and the only file written outside the
# scratch directory is the report itself.
# ============================================================================

set -u

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
DEFAULT_ROOT=$(dirname "$SCRIPT_DIR")

# --- Defaults ---------------------------------------------------------------
#
# `learnflow` is the suite of this farm's testing instances; the format is the
# readable one (markdown) because the point of this report is that a human reads
# it. The image is the one PHP image this project already builds and ships, and
# it is only used when this machine has no php of its own.
SUITE=learnflow
TO=infomd
IMAGE=tuchsoft/moodle-base:8.4
COLLECT=
OUTPUT=
INSTANCES_LIST=
NODE=
ROOT=
LIBRARY=
DOCKER=${DOCKER:-docker}
CONTAINER_ARTIFACTS=/var/www/behatresults
HEAD_LINES=20

# Fixed, absolute mount points *inside* the conversion container. Fixing them
# keeps the recipe identical whatever the artifacts directory is called here -
# and it is what lets the recipe name its inputs as container paths. (They must
# not sit on a system directory: mounting over /lib replaces the dynamic loader
# and every exec inside the container dies with ENOENT.)
CONTAINER_MOUNT_ARTIFACTS=/artifacts
CONTAINER_MOUNT_RECIPE=/recipe

usage() {
    cat <<'EOF'
Usage: suite-report.sh [options]

Turn the JUnit files a suite run left behind into one report - one row per
instance, plus a named row for every instance that left no artifacts.

Where the artifacts come from:
  (default)        the containers of --instances, read with
                   'docker cp <container>:<dir> -' (over ssh with --node)
  --collect DIR    a directory 'suite run --collect' already wrote, holding
                   <instance>/junit/run<N>/*.xml

Options:
  --instances LIST the instances the run was laid on (comma-separated). With
                   --collect an instance listed here that left nothing still gets
                   a row saying so - which is the whole point of naming them.
  --node TARGET    the machine that owns the containers: an ssh target
                   (user@host) or a context name from contexts.conf.
                   (default: none - the containers are reached here)
  --collect DIR    read the artifacts from that directory instead of asking the
                   containers. With --node it is a path on the node.
  --artifacts DIR  the artifacts directory *inside the containers*
                   (default: /var/www/behatresults)
  --suite NAME     suite name, for the title                  (default: learnflow)
  --to FORMAT      report format: infomd, info, infohtml      (default: infomd)
  --output FILE    where to write the report
                   (default: ./<suite>-report-<date>.<ext>)
  --image IMAGE    the php image used when this machine has no php
                   (default: tuchsoft/moodle-base:8.4)
  --library DIR    the IssueReporter checkout
                   (default: the IssueReporter next to the repository root)
  --root DIR       repository root, for contexts.conf
                   (default: the parent of this script's directory)
  --docker CMD     docker command                           (default: docker)
  -h, --help       this text

Exit codes:
  0  the report was written
  2  usage error, or artifacts that cannot be read
  3  the library, or the way to run it, is not usable
  4  the conversion failed

Examples:
  bash scripts/suite-report.sh --node z420 --instances learnflow-3,learnflow-4
  bash scripts/suite-report.sh --collect /tmp/collected --instances learnflow-1,learnflow-2
  bash scripts/suite-report.sh --node z420 --instances learnflow-3 --output /tmp/learnflow.md
EOF
}

# --- Talking to the user ----------------------------------------------------
#
# Same voice as suite-run.sh: the command says what it is doing, and a refusal is
# a sentence, not a stack trace.
log()  { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
warn() { printf '!!  %s\n' "$*" >&2; }
refuse()  { printf '[suite-report] refused: %s\n' "$*" >&2; exit "${REFUSE_CODE:-2}"; }

# Quotes a string for the other side of an ssh connection.
shell_quote() {
    local s="$1"
    printf "'%s'" "${s//\'/\'\\\'\'}"
}

# Escapes a string for a JSON string literal. Everything this script feeds the
# recipe is escaped through here, so a name with a quote in it cannot break the
# recipe - the recipe is built by hand, there is no jq to lean on.
json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    printf '%s' "$s"
}

# --- Scratch directory, and the promise that it goes away -------------------
#
# Why the trap: this script runs while the operator waits, so the usual outcome
# of "it went wrong" is a Ctrl-C - and a scratch directory that survives a Ctrl-C
# is exactly the litter the step promises not to leave. The container name is in
# the same trap because `docker run --rm` alone does not remove a container whose
# client was killed before it could reap it.
WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/suite-report.XXXXXX") || { echo "[suite-report] cannot create a scratch directory" >&2; exit 2; }
CONTAINER_NAME=
cleanup() {
    if [ -n "$CONTAINER_NAME" ]; then
        "$DOCKER" rm -f "$CONTAINER_NAME" >/dev/null 2>&1
    fi
    rm -rf "$WORKDIR"
}
trap cleanup EXIT

# --- Argument parsing -------------------------------------------------------

while [ $# -gt 0 ]; do
    case "$1" in
    --instances) INSTANCES_LIST="${2:-}"; shift 2 ;;
    --node)      NODE="${2:-}"; shift 2 ;;
    --collect)   COLLECT="${2:-}"; shift 2 ;;
    --artifacts) CONTAINER_ARTIFACTS="${2:-}"; shift 2 ;;
    --suite)     SUITE="${2:-}"; shift 2 ;;
    --to)        TO="${2:-}"; shift 2 ;;
    --output)    OUTPUT="${2:-}"; shift 2 ;;
    --image)     IMAGE="${2:-}"; shift 2 ;;
    --library)   LIBRARY="${2:-}"; shift 2 ;;
    --root)      ROOT="${2:-}"; shift 2 ;;
    --docker)    DOCKER="${2:-}"; shift 2 ;;
    -h|--help)   usage; exit 0 ;;
    --)          shift; break ;;
    *)           usage >&2; refuse "unknown option '$1'" ;;
    esac
done
[ $# -eq 0 ] || { usage >&2; refuse "unexpected argument '$1'"; }

ROOT="${ROOT:-$DEFAULT_ROOT}"

# The library lives next to the repository, in both trees this is used from
# (…/Progetti/Moodle_versions and …/Progetti/IssueReporter).
[ -n "$LIBRARY" ] || LIBRARY="$(dirname "$ROOT")/IssueReporter"

# --- The node, when there is one --------------------------------------------
#
# A *context name* and an ssh target are both accepted: the caller may have
# either. contexts.conf is the project's own registry, so a name is looked up
# there; anything that is not a registered name is taken as an ssh target.
context_lookup() {  # <name> -> "<ssh-target> <remote-root>"
    local conf="$ROOT/contexts.conf" want="$1" name target root
    [ -f "$conf" ] || return 1
    while read -r name target root; do
        case "$name" in ''|\#*) continue ;; esac
        name="${name#\*}"
        [ "$name" = "$want" ] || continue
        printf '%s %s\n' "$target" "${root:-}"
        return 0
    done < "$conf"
    return 1
}

NODE_TARGET=
NODE_ROOT=
if [ -n "$NODE" ]; then
    if resolved="$(context_lookup "$NODE")"; then
        NODE_TARGET="${resolved%% *}"
        NODE_ROOT="${resolved#* }"
        [ "$NODE_ROOT" = "$NODE_TARGET" ] && NODE_ROOT=""
        note "node '$NODE' -> $NODE_TARGET${NODE_ROOT:+ (root $NODE_ROOT)}"
    else
        NODE_TARGET="$NODE"
    fi
fi

# The farm's key, when this machine keeps it as a file. The CLI's own
# delegations assume it is already in the ssh config or the agent (true on the
# Mac); inside a container it is simply a key next to the other keys, and ssh
# there has no alias for the farm at all. Either way `ssh <target>` is what runs;
# this only adds the identity when it is sitting in a file we can name.
SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=10"
for key in "$HOME/.ssh/xeon_z420" ; do
    [ -f "$key" ] && SSH_OPTS="$SSH_OPTS -i $key"
done

ssh_node() {  # <command> - runs it where the docker daemon of the node is
    if [ -n "$NODE_TARGET" ]; then
        # shellcheck disable=SC2086
        ssh $SSH_OPTS "$NODE_TARGET" "$1"
    else
        bash -c "$1" </dev/null
    fi
}

# --- Where the artifacts come from ------------------------------------------
#
# Everything is staged under one directory here, so that "the directory the
# converter reads" is a single thing whatever the source was and wherever the
# conversion runs.
ARTIFACTS_DIR="$WORKDIR/artifacts"
mkdir -p "$ARTIFACTS_DIR"

if [ -n "$COLLECT" ]; then
    # A collected directory: '<instance>/junit/run<N>/*.xml'.
    if [ -n "$NODE_TARGET" ]; then
        log "pulling $COLLECT from $NODE_TARGET"
        if ! ssh_node "test -d $(shell_quote "$COLLECT")"; then
            refuse "no such directory on $NODE_TARGET: $COLLECT
  Did the run collect anything? 'suite run --collect DIR' writes DIR/<instance>/ on the node."
        fi
        mkdir -p "$ARTIFACTS_DIR/src"
        # tar over ssh, exactly like the payload delivery. pipefail *inside the
        # subshell* is the load-bearing part: without it a pipeline answers with
        # the status of its last command, so an ssh that died half way would
        # still look like a successful extraction of a truncated stream.
        if ! ( set -o pipefail
               # shellcheck disable=SC2086
               ssh $SSH_OPTS "$NODE_TARGET" "tar -C $(shell_quote "$COLLECT") -cf - ." \
                   | tar -C "$ARTIFACTS_DIR/src" -xf - ); then
            refuse "could not pull $COLLECT from $NODE_TARGET (the transfer failed part way)"
        fi
        ARTIFACTS_DIR="$ARTIFACTS_DIR/src"
    else
        [ -d "$COLLECT" ] || refuse "no such directory: $COLLECT
  'suite run --collect DIR' writes DIR/<instance>/ - point --collect at it.
  With no --collect, the containers themselves are asked (that needs --instances)."
        ARTIFACTS_DIR=$(cd "$COLLECT" && pwd) || refuse "cannot resolve the path of $COLLECT"
    fi
    SOURCE_NOTE="$COLLECT${NODE_TARGET:+ (from $NODE_TARGET)}"
else
    # The artifacts are still inside the containers: one 'docker cp' per instance
    # into a pipe, extracted straight into <instance>/ right here. Nothing is
    # written on the node, and nothing is kept over there.
    [ -n "$INSTANCES_LIST" ] || refuse "no source: pass --collect DIR, or name the instances with --instances so their containers can be asked
  (the containers are named after the instances: moodle-<instance>-webserver-1)"
    if [ -z "$NODE_TARGET" ] && ! command -v "$DOCKER" >/dev/null 2>&1; then
        refuse "no docker on this machine and no --node: one of the two is needed to reach the containers"
    fi
    log "reading the artifacts out of the containers${NODE_TARGET:+ on $NODE_TARGET}"
    # The list is split on commas by hand, with IFS left alone on purpose: the
    # commands below are run with IFS as it is, and a loop that leaves IFS set to
    # a comma turns every option string of this script into a single word.
    for name in $(printf '%s' "$INSTANCES_LIST" | tr ',' ' '); do
        name="${name//[[:space:]]/}"
        [ -n "$name" ] || continue
        container="moodle-$name-webserver-1"
        mkdir -p "$ARTIFACTS_DIR/$name"
        # The same pipe as the parent command, and the same reason for pipefail:
        # 'docker cp <container>:<dir> -' writes a tar on its stdout, so one
        # transfer brings the tree and no temporary file appears on the node.
        # A container that cannot be read is *not* fatal: that instance simply
        # has no artifacts, and it must show up in the report saying so.
        if ( set -o pipefail
             ssh_node "$DOCKER cp $(shell_quote "$container:$CONTAINER_ARTIFACTS") -" \
                 | tar -C "$ARTIFACTS_DIR/$name" -xf - ) 2>"$WORKDIR/$name.pull.err"; then
            n=$(find "$ARTIFACTS_DIR/$name" -name '*.xml' -path '*/junit/*' 2>/dev/null | grep -c .)
            note "$name: $container -> $n JUnit file(s)"
        else
            warn "instance '$name': could not read $CONTAINER_ARTIFACTS out of $container - it is named in the report as without outcome"
            head -1 "$WORKDIR/$name.pull.err" | sed 's/^/    /' >&2
        fi
    done
    SOURCE_NOTE="the containers on ${NODE_TARGET:-this machine} ($CONTAINER_ARTIFACTS inside them)"
fi

# --- The instances ----------------------------------------------------------
#
# The caller's list first (that order is kept: it is the shape of the run), then
# whatever else the staged directory holds. The union matters in both
# directions: --instances names the instances that *should* be here (so a silent
# one is named, not dropped); the directory names the ones that actually
# answered (so an instance the caller did not list is not lost either).
INSTANCES=()
add_instance() {
    local name="$1" seen
    for seen in ${INSTANCES[@]+"${INSTANCES[@]}"}; do
        [ "$seen" = "$name" ] && return 0
    done
    INSTANCES+=("$name")
}

if [ -n "$INSTANCES_LIST" ]; then
    for name in $(printf '%s' "$INSTANCES_LIST" | tr ',' ' '); do
        name="${name//[[:space:]]/}"
        [ -n "$name" ] && add_instance "$name"
    done
fi

# A directory under the staged root counts as an instance when it looks like one:
# it holds junit/, or the files a run leaves (part-*.log, executed-run*.list…),
# or - the shape 'docker cp' gives - a run directory inside it that does. Without
# this test a --collect pointing where it should not turns every subdirectory into
# a phantom instance and the "there is nothing here" refusal never fires.
looks_collected() {  # <dir>
    [ -d "$1/junit" ] && return 0
    [ -n "$(find "$1" -maxdepth 1 \( -name 'part-*.log' -o -name 'executed-run*.list' \
        -o -name 'reference.list' -o -name 'init.log' \) -print -quit 2>/dev/null)" ] && return 0
    [ -n "$(find "$1" -mindepth 2 -maxdepth 3 -type d -name junit -print -quit 2>/dev/null)" ]
}

while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    looks_collected "$dir" && add_instance "$(basename "$dir")"
done <<EOF
$(find "$ARTIFACTS_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | LC_ALL=C sort)
EOF

[ "${#INSTANCES[@]}" -gt 0 ] || refuse "no instances to report on: nothing under $SOURCE_NOTE looks like a run's artifacts
  (an instance directory holds junit/, or the files the run leaves - part-*.log, executed-run*.list)"

# --- The JUnit files of one instance ----------------------------------------
#
# Two shapes reach here. The collected one keeps the junit directory right under
# the instance (<instance>/junit/run<N>/). The one 'docker cp' gives keeps the
# container's own tree (<instance>/behatresults/<run-id>/junit/run<N>/), and over
# there a container holds *every* run it ever did: several suites, several times.
# So a run has to be chosen, and the choice is not by date alone - the run of the
# suite being reported wins (its id starts with the suite's name), and among
# those the newest, because the id ends with its timestamp. Without that, two
# runs of the same suite in one container would be summed into one row and the
# totals would be a lie.
instance_junit_dir() {  # <instance dir> -> the junit directory to read, or nothing
    local inst="$1" d name best="" any=""
    # The collected shape: the junit directory sits right under the instance.
    if [ -d "$inst/junit" ]; then
        printf '%s\n' "$inst/junit"
        return 0
    fi
    # The shape 'docker cp' gives: <instance>/<artifacts dir>/<run-id>/junit. The
    # find output is sorted, and a run id ends with its timestamp, so the last
    # match of a given name is the newest run of that name.
    while IFS= read -r d; do
        [ -n "$d" ] || continue
        name="$(basename "$(dirname "$d")")"
        any="$d"
        case "$name" in "$SUITE"-*) best="$d" ;; esac
    done <<EOF
$(find "$inst" -mindepth 2 -maxdepth 3 -type d -name junit 2>/dev/null | LC_ALL=C sort)
EOF
    if [ -n "$best" ]; then
        printf '%s\n' "$best"
    elif [ -n "$any" ]; then
        printf '%s\n' "$any"
    fi
    return 0
}

instance_junit_files() {  # <instance dir> -> one JUnit file per line, ordered by run
    local junit
    junit="$(instance_junit_dir "$1")"
    [ -n "$junit" ] || return 0
    find "$junit" -mindepth 2 -maxdepth 2 -name '*.xml' -type f 2>/dev/null | LC_ALL=C sort
}

# --- What runs the conversion -----------------------------------------------
#
# Native php when this machine has one that can do the job; a container of ours
# when it has not. This is decided *before* the recipe is written, because the
# paths inside the recipe are the paths the converter will see - the local ones
# for php here, the mounted ones for the container.
#
# Nothing above this line assumed a particular machine: the command runs where
# the report is meant to be written, and that is where it writes it.
php_here() {
    command -v php >/dev/null 2>&1 || return 1
    # A php that cannot read XML cannot read JUnit either: this is the check that
    # decides the fallback, so it asks for the two things the library needs.
    php -r 'exit((class_exists("DOMDocument") && function_exists("simplexml_load_string")) ? 0 : 1);' 2>/dev/null
}
[ -f "$LIBRARY/bin/console" ] || { printf '[suite-report] refused: %s/bin/console is not there - is this the IssueReporter checkout?\n  Point --library at it.\n' "$LIBRARY" >&2; exit 3; }
[ -f "$LIBRARY/vendor/autoload.php" ] || { printf '[suite-report] refused: %s is a checkout without its vendor/ - run composer install there, or point --library at a complete one.\n' "$LIBRARY" >&2; exit 3; }

if php_here; then
    CONVERT_PREFIX="$ARTIFACTS_DIR"
    CONVERT_NATIVE=1
    CONVERT_MODE="the php on this machine ($(command -v php))"
else
    CONVERT_PREFIX="$CONTAINER_MOUNT_ARTIFACTS"
    CONVERT_NATIVE=0
    CONVERT_MODE="a container ($IMAGE)"
    "$DOCKER" image inspect "$IMAGE" >/dev/null 2>&1 ||
        { printf '[suite-report] refused: no usable php on this machine, and the image %s is not in this docker daemon.\n  Build it with the project, or point --image at one that has php.\n' "$IMAGE" >&2; exit 3; }
fi

# --- The recipe -------------------------------------------------------------
#
# One group per instance, one file leaf per JUnit file inside it. Leaves are
# named after their run: a parsed JUnit report takes its name from the XML (the
# suite name, the same in every slot), and the library refuses two siblings with
# the same name - so each leaf is given the one name that cannot be repeated.
RECIPE="$WORKDIR/recipe.json"
DATE_ISO=$(date +%Y-%m-%d)
ROOT_NAME="$SUITE $DATE_ISO"
{
    printf '{\n'
    printf '  "name": "%s",\n' "$(json_escape "$ROOT_NAME")"
    printf '  "to": "%s",\n' "$(json_escape "$TO")"
    printf '  "inputs": [\n'
    first_instance=1
    silent_instances=()
    for name in ${INSTANCES[@]+"${INSTANCES[@]}"}; do
        files="$(instance_junit_files "$ARTIFACTS_DIR/$name")"
        # A group with no children is how "no outcomes" is said: the library
        # renders it as a row of zeros. The name says *why* the row is empty,
        # because a bare zero row is also what a suite with nothing to report
        # looks like, and those two must never be confusable (rule R12).
        group_name="$name"
        if [ -z "$files" ]; then
            group_name="$name (no artifacts)"
            silent_instances+=("$name")
        fi
        [ "$first_instance" = 1 ] || printf ',\n'
        first_instance=0
        printf '    { "name": "%s", "inputs": [' "$(json_escape "$group_name")"
        first_file=1
        while IFS= read -r file; do
            [ -n "$file" ] || continue
            [ "$first_file" = 1 ] || printf ', '
            first_file=0
            # The path the *converter* will see: the local one when php runs
            # here, the mounted one when the conversion runs in a container.
            printf '{ "type": "junit", "name": "%s", "path": "%s" }' \
                "$(json_escape "${file#"$ARTIFACTS_DIR"/}")" "$(json_escape "$CONVERT_PREFIX/${file#"$ARTIFACTS_DIR"/}")"
        done <<EOF
$files
EOF
        printf '] }'
    done
    printf '\n  ]\n'
    printf '}\n'
} > "$RECIPE"

for name in ${silent_instances[@]+"${silent_instances[@]}"}; do
    warn "instance '$name' left no artifacts: it is named as such in the report instead of being dropped"
done
# And when *every* instance is silent, say it in the one place a reader of the
# report cannot miss it: the library's own closing line for an empty report is
# "No issues found. Everything looks good!", which is the sentence this whole
# step exists to keep from being the last word.
if [ "${#silent_instances[@]}" = "${#INSTANCES[@]}" ]; then
    warn "no instance produced any outcome: the report below says nothing about whether anything passed"
fi

# --- The conversion ---------------------------------------------------------

case "$TO" in
infomd)   EXT=md ;;
info)     EXT=txt ;;
infohtml) EXT=html ;;
*)        EXT="$TO" ;;
esac
if [ -z "$OUTPUT" ]; then
    OUTPUT="$PWD/$SUITE-report-$DATE_ISO.$EXT"
fi
OUTPUT_DIR=$(dirname "$OUTPUT")
mkdir -p "$OUTPUT_DIR" || refuse "cannot create the directory of the report: $OUTPUT_DIR"

log "report: suite '$SUITE', format '$TO'"
note "instances: ${INSTANCES[*]}"
note "artifacts: $SOURCE_NOTE"

log "converting with $CONVERT_MODE"
# The report is written from the converter's stdout (the library sends its
# progress to stderr) into the scratch directory, and moved into place only on
# success: a failed conversion must not leave a half-written report where a
# complete one is expected.
if [ "$CONVERT_NATIVE" = 1 ]; then
    if ! php "$LIBRARY/bin/console" convert --config "$RECIPE" > "$WORKDIR/report.$EXT"; then
        printf '[suite-report] refused: the conversion failed (see the messages above).\n' >&2
        exit 4
    fi
else
    CONTAINER_NAME="suite-report-$$"
    # The library and the artifacts go in read-only: this command reads evidence
    # and writes one report, so nothing it mounts may change under it.
    if ! "$DOCKER" run --rm --name "$CONTAINER_NAME" --entrypoint php \
            -v "$LIBRARY:/issue-reporter:ro" \
            -v "$ARTIFACTS_DIR:$CONTAINER_MOUNT_ARTIFACTS:ro" \
            -v "$WORKDIR:$CONTAINER_MOUNT_RECIPE:ro" \
            "$IMAGE" /issue-reporter/bin/console convert \
            --config "$CONTAINER_MOUNT_RECIPE/recipe.json" > "$WORKDIR/report.$EXT"; then
        printf '[suite-report] refused: the conversion failed (see the messages above).\n' >&2
        exit 4
    fi
fi

mv "$WORKDIR/report.$EXT" "$OUTPUT" || refuse "cannot write the report to $OUTPUT"

# --- Where it is, and what it says ------------------------------------------
#
# The path is printed as an absolute one (that is what the reader needs to open
# it) and it is the *last* line, so the answer to "where did it put it" is what
# the terminal shows at the end.
note "$(wc -l < "$OUTPUT" | tr -d ' ') line(s), $(wc -c < "$OUTPUT" | tr -d ' ') byte(s)"
case "$TO" in
infomd | info | infohtml)
    log "first $HEAD_LINES line(s)"
    head -n "$HEAD_LINES" "$OUTPUT"
    ;;
*)
    note "format '$TO' is not a readable one: open it with the tool that reads it"
    ;;
esac
log "report written: $OUTPUT"
exit 0
