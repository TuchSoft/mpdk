#!/bin/bash

# ============================================================================
# suite-run.sh - run one Behat suite on several instances at once.
#
#   bash scripts/suite-run.sh [options]
#
# Why a script of its own instead of `moodle test`: `moodle test` filters a
# suite by component tag *inside one* instance, so it never uses Moodle's own
# division. This one does: the suite is cut into as many parts as there are
# workstations, each part runs on its own Behat run site ("slot"), and the parts
# run side by side.
#
# The shape (plan, section 6). The fixed cost of an instance - database,
# webserver, Selenium - is paid once, so the workstations want *few instances
# with several slots* rather than many instances with one. The default is the
# plan's: min(nproc - 1, 6) workstations, on 2 instances x 3 slots.
#
# The division is Moodle's own (`profile_guided_allocate`,
# public/lib/behat/classes/behat_config_util.php:846) and a pure function of
# four inputs: the feature list, the weights, the number of parts, the part
# number. Two instances agree only if all four agree, so the script does two
# things instead of hoping:
#
#   1. it freezes the weights: one step-count file, generated once on the
#      *head* instance, copied to every other instance and injected as
#      BEHAT_FEATURE_STEP_FILE (research note RICERCA-DIVISIONE.md section 4);
#   2. it freezes nothing else and *checks the result* instead: the scenario
#      list each part would run is read with `--dry-run --format=moodle_list`
#      (no browser, no test), the parts are unioned, and the union is compared
#      with the whole suite read from the head. One missing or doubled scenario
#      stops the command before the first test starts (rule R5). With identical
#      instances the union equals the suite by construction; this is what proves
#      that the instances really are identical.
#
# How the constant is injected without editing an instance's config.php:
# PHP_INI_SCAN_DIR puts a directory of ours on the ini scan path, an ini file in
# it sets auto_prepend_file, and that file defines the constant. The variable
# travels in the environment, so the children `init.php` spawns see it too:
# init.php calls `php util.php`, which calls `php util_single_run.php`, and a
# `-d` flag on the outer command would not survive that chain. Measured on the
# farm 15/10/2026 against the containers as they are.
#
# Where this runs: on the machine that owns the Docker daemon of the instances
# (the node, reached over SSH; or the Mac for the Mac's own instances). It
# creates no container, no volume and no job that outlives it, and it leaves
# nothing on a host disk: every artifact lives inside the containers (--artifacts)
# and the scratch directory is removed on exit. Beyond the Behat run maps and
# run sites that `init.php` is explicitly asked to prepare, no instance
# configuration is touched. Details: REPORT-LANCIATORE.md.
# ============================================================================

set -u

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
DEFAULT_ROOT=$(dirname "$SCRIPT_DIR")

# --- Defaults ---------------------------------------------------------------
#
# `learnflow` is the suite of this farm's six testing instances (theme_learnflow,
# the plugin every one of them carries). Everything else has a default, so
# `bash scripts/suite-run.sh` on its own does something sensible.
SUITE=learnflow
PROFILE=default
TAGS=
INSTANCES_LIST=
SLOTS=
POSTS=
HEAD=
ARTIFACTS=/var/www/behatresults
FREEZE_DIR=/var/www/behatfreeze
WEIGHTS=
REGEN_WEIGHTS=0
CHECK_ONLY=0
NO_PREP=0
COLLECT=
ROOT=
DOCKER=${DOCKER:-docker}
PHP_SCAN_DIR=/usr/local/etc/php/conf.d
CAP_DEFAULT=6      # the cap on workstations the plan settled on for this class of machine
AUTO_INSTANCES=2   # how many instances the automatic choice takes

usage() {
    cat <<'EOF'
Usage: suite-run.sh [options]

Run one Behat suite on several instances in parallel, with a coverage check that
stops the run when the parts do not add up to the suite.

Options:
  --suite NAME        Behat suite to run (default: learnflow)
  --profile NAME      Behat profile (default: default)
  --tags EXPR         Behat tags filter, e.g. '@theme_learnflow' (default: none)
  --instances LIST    comma-separated instances (default: the first two running
                      testing instances in <root>/instances, by name)
  --slots N           slots (run sites) per instance; also sets the number of parts
  --posts N           workstations to fill (default: min(nproc-1, 6))
  --head NAME         instance that freezes the division - the weights and the
                      reference list of the whole suite (default: the first
                      instance of --instances)
  --artifacts DIR     directory *inside the containers* for this run's artifacts
                      (default: /var/www/behatresults)
  --freeze-dir DIR    directory inside the containers holding the frozen
                      division input (default: /var/www/behatfreeze)
  --weights FILE      path of the frozen step-count file inside the containers
                      (default: <freeze-dir>/stepcount-<suite>.json)
  --regen-weights     regenerate the frozen weights even when every instance
                      already has an identical copy
  --check             stop after the coverage check: launch nothing
  --no-prep           do not run init.php; use the run maps already on disk
                      (fails loudly when they are not the ones asked for)
  --collect DIR       copy each instance's artifacts into DIR/<instance>/ at the end
  --root DIR          repository root, for instance discovery (default: the parent
                      of this script's directory)
  --php-scan-dir DIR  the image's PHP ini scan directory (default:
                      /usr/local/etc/php/conf.d)
  --docker CMD        docker command (default: docker, or $DOCKER)
  -h, --help          this text

Exit codes:
  0  every part ran and the coverage is complete
  1  some scenarios failed, or the executed coverage is incomplete
  2  usage error, or an instance that is not usable
  3  the machine cannot carry the shape that was asked for
  4  preparing a Behat run site failed
  5  the coverage check refused: the parts do not add up to the suite

Examples:
  bash scripts/suite-run.sh --check
  bash scripts/suite-run.sh --suite learnflow --tags '@theme_learnflow'
  bash scripts/suite-run.sh --instances learnflow-1,learnflow-2 --slots 1
EOF
}

# --- Talking to the user ----------------------------------------------------
#
# Every step says what it is doing: a long run that prints nothing is a run that
# nobody can follow or stop (R11).

log()  { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
warn() { printf '!!  %s\n' "$*" >&2; }

# A refusal exits with a code of its own, so a caller can tell "the machine
# cannot do this" from "the run failed".
refuse() { printf '[suite-run] refused: %s\n' "$*" >&2; exit "${REFUSE_CODE:-2}"; }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/suite-run.XXXXXX") || { echo "[suite-run] cannot create a scratch directory" >&2; exit 2; }
trap 'rm -rf "$WORKDIR"' EXIT

# --- Argument parsing -------------------------------------------------------

while [ $# -gt 0 ]; do
    case "$1" in
    --suite)         SUITE="${2:-}"; shift 2 ;;
    --profile)       PROFILE="${2:-}"; shift 2 ;;
    --tags)          TAGS="${2:-}"; shift 2 ;;
    --instances)     INSTANCES_LIST="${2:-}"; shift 2 ;;
    --slots)         SLOTS="${2:-}"; shift 2 ;;
    --posts)         POSTS="${2:-}"; shift 2 ;;
    --head)          HEAD="${2:-}"; shift 2 ;;
    --artifacts)     ARTIFACTS="${2:-}"; shift 2 ;;
    --freeze-dir)    FREEZE_DIR="${2:-}"; shift 2 ;;
    --weights)       WEIGHTS="${2:-}"; shift 2 ;;
    --regen-weights) REGEN_WEIGHTS=1; shift ;;
    --check)         CHECK_ONLY=1; shift ;;
    --no-prep)       NO_PREP=1; shift ;;
    --collect)       COLLECT="${2:-}"; shift 2 ;;
    --root)          ROOT="${2:-}"; shift 2 ;;
    --php-scan-dir)  PHP_SCAN_DIR="${2:-}"; shift 2 ;;
    --docker)        DOCKER="${2:-}"; shift 2 ;;
    -h|--help)       usage; exit 0 ;;
    --)              shift; break ;;
    *)               usage >&2; refuse "unknown option '$1'" ;;
    esac
done
[ $# -eq 0 ] || { usage >&2; refuse "unexpected argument '$1'"; }

ROOT="${ROOT:-$DEFAULT_ROOT}"
INSTANCES_DIR="$ROOT/instances"
# One weights file per suite: the cache check below then means "these instances
# already agree on the weights *of this suite*", which is the only thing the
# division cares about.
[ -n "$WEIGHTS" ] || WEIGHTS="$FREEZE_DIR/stepcount-$SUITE.json"

# The values below end up inside a `sh -c` string in a container: they are kept
# to a safe alphabet instead of being quoted and hoped for. R1: refuse what we
# do not understand, explicitly.
safe_word() {  # <what> <value> [allow-space]
    case "$2" in
    *[\'\"\`\$\;\&\|\<\>\\]*|*" "*) refuse "$1 has characters we do not pass through: '$2'" ;;
    esac
}
safe_path() {  # container paths we hand to a shell inside a container
    case "$1" in
    /*) ;;
    *) refuse "container paths must be absolute: '$1'" ;;
    esac
    case "$1" in *[\'\"\`\$\;\&\|\<\>]*|*" "*) refuse "container path has characters we do not pass through: '$1'" ;; esac
}
safe_word --suite "$SUITE"
safe_word --profile "$PROFILE"
[ -n "$TAGS" ] && safe_word --tags "$TAGS"
safe_path "$ARTIFACTS"; safe_path "$FREEZE_DIR"; safe_path "$WEIGHTS"; safe_path "$PHP_SCAN_DIR"
case "${POSTS:-}" in *[!0-9]*) refuse "--posts must be a number, got '$POSTS'" ;; esac
case "${SLOTS:-}" in *[!0-9]*) refuse "--slots must be a number, got '$SLOTS'" ;; esac

# --- Docker plumbing --------------------------------------------------------

container_of()     { printf 'moodle-%s-webserver-1\n' "$1"; }
have_container()   { "$DOCKER" inspect "$1" >/dev/null 2>&1; }
container_state()  { "$DOCKER" inspect -f '{{.State.Status}}' "$1" 2>/dev/null; }

# Runs a command inside a container as the user Behat runs as, with the frozen
# division input on the ini scan path (header, "How the constant is injected").
dx()     { local c="$1"; shift; "$DOCKER" exec -u www-data -e "PHP_INI_SCAN_DIR=$PHP_SCAN_DIR:$FREEZE_DIR/ini" "$c" "$@"; }
dxroot() { local c="$1"; shift; "$DOCKER" exec -u root "$c" "$@"; }
# The two writers that need stdin (a heredoc, a pipe): docker exec forwards its
# standard input only with -i, and `cat > file` on a closed stdin writes an
# empty file without complaining - a silent corruption, so it has its own name.
dxin()     { local c="$1"; shift; "$DOCKER" exec -i -u www-data -e "PHP_INI_SCAN_DIR=$PHP_SCAN_DIR:$FREEZE_DIR/ini" "$c" "$@"; }
dxrootin() { local c="$1"; shift; "$DOCKER" exec -i -u root "$c" "$@"; }

# The Moodle tree inside a container. 5.2 and 5.3 keep the docroot in public/,
# older versions directly in /var/www/html: asking the container beats guessing.
detect_docroot() {
    if "$DOCKER" exec "$1" test -f /var/www/html/public/admin/tool/behat/cli/run.php >/dev/null 2>&1; then
        printf '/var/www/html/public\n'
    else
        printf '/var/www/html\n'
    fi
}

# $CFG->behat_dataroot as the instance declares it: read from its config.php, so
# the script follows the instance instead of a path we assume.
detect_dataroot() {
    "$DOCKER" exec "$1" grep -m1 'CFG->behat_dataroot' /var/www/html/config.php 2>/dev/null |
        sed -n "s/.*=[[:space:]]*'\([^']*\)'.*/\1/p"
}

# Prints the first lines of one of the gate's lists, and says how many were not
# shown: a truncated list that looks complete would be worse than no list.
show_list() {  # <count> <what> <lines>
    [ "$1" != 0 ] || return 0
    printf '  %s %s:\n' "$1" "$2"
    printf '%s\n' "$3" | head -25
    [ "$1" -gt 25 ] && printf '  ... and %s more\n' "$(( $1 - 25 ))"
    return 0
}

in_instances() {  # <name>
    local n
    for n in "${INSTANCES[@]}"; do [ "$n" = "$1" ] && return 0; done
    return 1
}

# --- Instance list ----------------------------------------------------------

log "suite-run.sh: suite '$SUITE' (profile '$PROFILE')${TAGS:+, tags '$TAGS'}"

if [ -z "$INSTANCES_LIST" ]; then
    # No explicit list: take the running testing instances the CLI already knows
    # about, in name order. Which ones were picked is printed: a hidden choice is
    # a choice nobody can debug.
    [ -d "$INSTANCES_DIR" ] || refuse "no --instances given and no instances directory at $INSTANCES_DIR"
    for dir in "$INSTANCES_DIR"/*; do
        [ -f "$dir/config.env" ] || continue
        name=$(basename "$dir")
        mode=$(sed -n 's/^CFG_MODE=\(.*\)$/\1/p' "$dir/config.env" | head -1)
        [ "$mode" = testing ] || continue
        have_container "$(container_of "$name")" || continue
        INSTANCES_LIST="${INSTANCES_LIST:+$INSTANCES_LIST,}$name"
    done
    [ -n "$INSTANCES_LIST" ] || refuse "no running testing instance found under $INSTANCES_DIR"
fi

INSTANCES=()
old_ifs=$IFS
IFS=,
for name in $INSTANCES_LIST; do
    IFS=$old_ifs
    [ -n "$name" ] || continue
    case "$name" in *[!A-Za-z0-9._-]*) refuse "instance name '$name' has characters we do not allow" ;; esac
    if in_instances "$name"; then
        # Two equal entries would hand the same run map to two jobs: the union
        # would then contain everything twice, which is exactly what the
        # coverage check refuses. Say it now, with the reason.
        refuse "instance '$name' is listed twice: one instance cannot hold two jobs on the same slot"
    fi
    INSTANCES+=("$name")
    IFS=,
done
IFS=$old_ifs
N_INSTANCES=${#INSTANCES[@]}
[ "$N_INSTANCES" -gt 0 ] || refuse "no instance to run on"
[ "$N_INSTANCES" -le "$AUTO_INSTANCES" ] || note "using $N_INSTANCES instances: ${INSTANCES[*]}"
log "instances: ${INSTANCES[*]}"

# --- The shape --------------------------------------------------------------
#
# The plan's rule: fill the machine, never overfill it. nproc - 1 leaves one
# core to the docker daemon, the databases and Selenium; the cap of 6 is the
# number the plan settled on for this class of machine.

CORES=$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)
CAPACITY=$((CORES - 1))
[ "$CAPACITY" -gt "$CAP_DEFAULT" ] && CAPACITY=$CAP_DEFAULT
[ "$CAPACITY" -lt 1 ] && CAPACITY=1

POSTS="${POSTS:-$CAPACITY}"
[ "$POSTS" -ge 1 ] || refuse "--posts must be at least 1"
[ -z "$SLOTS" ] || POSTS=$((SLOTS * N_INSTANCES))

if [ "$POSTS" -gt "$CAPACITY" ]; then
    REFUSE_CODE=3 refuse "$POSTS workstations asked for, but this machine carries $CAPACITY (nproc $CORES - 1, cap $CAP_DEFAULT).
Lay the work over more instances (--instances a,b,c) or ask for fewer parts (--posts)."
fi

# Parts are handed to the instances in contiguous blocks of runs, which is how
# the farm has always run them: one run.php per instance over its own range.
SLOTS_PER=$(( (POSTS + N_INSTANCES - 1) / N_INSTANCES ))
PART_INSTANCE=(); PART_RUN=()
run_no=0
for name in "${INSTANCES[@]}"; do
    assigned=0
    while [ "$assigned" -lt "$SLOTS_PER" ] && [ "$run_no" -lt "$POSTS" ]; do
        run_no=$((run_no + 1)); assigned=$((assigned + 1))
        PART_INSTANCE+=("$name"); PART_RUN+=("$run_no")
    done
done

log "shape: $N_INSTANCES instance(s) x $SLOTS_PER slot(s) = $POSTS workstation(s) (capacity $CAPACITY, nproc $CORES)"

# The run directory, the same name on every instance, inside the containers.
RUNID="${SUITE}-${POSTS}p-$(date +%Y%m%d-%H%M%S)"
ART="$ARTIFACTS/$RUNID"

printf '    %-4s %-14s %-6s %s\n' job instance run "scenario list"
for i in $(seq 1 "$POSTS"); do
    printf '    %-4s %-14s %-6s %s\n' "$i" "${PART_INSTANCE[$((i - 1))]}" "${PART_RUN[$((i - 1))]}" "$ART/forecast-run$i.list"
done

# --- Preflight --------------------------------------------------------------
#
# A run must not start on an environment that is not there (R9): container
# running, Behat CLI present, Behat test environment enabled. All of it before
# anything is written.

DOCROOT_OF=()
ROOT_OF=()
DATAROOT_OF=()
idx=0
for name in "${INSTANCES[@]}"; do
    c=$(container_of "$name")
    have_container "$c" || refuse "instance '$name': container '$c' does not exist"
    [ "$(container_state "$c")" = running ] || refuse "instance '$name': container '$c' is not running"
    docroot=$(detect_docroot "$c")
    "$DOCKER" exec "$c" test -f "$docroot/admin/tool/behat/cli/init.php" >/dev/null 2>&1 ||
        refuse "instance '$name': no Behat CLI at $docroot/admin/tool/behat/cli/init.php"
    dataroot=$(detect_dataroot "$c")
    [ -n "$dataroot" ] || refuse "instance '$name': cannot read \$CFG->behat_dataroot from its config.php"
    "$DOCKER" exec "$c" test -f "$dataroot/test_environment_enabled.txt" >/dev/null 2>&1 ||
        refuse "instance '$name': $dataroot/test_environment_enabled.txt is missing - the Behat test environment was never enabled there ('moodle up $name' does it)"
    DOCROOT_OF[$idx]="$docroot"
    ROOT_OF[$idx]="$(dirname "$docroot")"
    DATAROOT_OF[$idx]="$dataroot"
    note "$name: container $c, docroot $docroot, behat dataroot $dataroot"
    idx=$((idx + 1))
done

# The head: the one instance that computes the frozen division input and the
# reference list of the whole suite. The plan's rule is "one head divides the
# suite, every worker is given the same plan" (section 7).
HEAD="${HEAD:-${INSTANCES[0]}}"
HEAD_CONTAINER=$(container_of "$HEAD")
have_container "$HEAD_CONTAINER" || refuse "head '$HEAD': container '$HEAD_CONTAINER' does not exist"
[ "$(container_state "$HEAD_CONTAINER")" = running ] || refuse "head '$HEAD': container '$HEAD_CONTAINER' is not running"
if in_instances "$HEAD"; then
    HEAD_DATAROOT=${DATAROOT_OF[0]}
    HEAD_ROOT=${ROOT_OF[0]}
    HEAD_DOCROOT=${DOCROOT_OF[0]}
    HEAD_BEHATMAP="$HEAD_DATAROOT/behatrun/behat/behat.yml"
else
    # A head outside the instance list only freezes: it runs no part.
    HEAD_DOCROOT=$(detect_docroot "$HEAD_CONTAINER")
    HEAD_ROOT=$(dirname "$HEAD_DOCROOT")
    HEAD_DATAROOT=$(detect_dataroot "$HEAD_CONTAINER")
    HEAD_BEHATMAP="$HEAD_DATAROOT/behatrun/behat/behat.yml"
    [ -n "$HEAD_DATAROOT" ] || refuse "head '$HEAD': cannot read \$CFG->behat_dataroot from its config.php"
    note "head '$HEAD' is not one of the instances: it will only freeze the division"
fi
log "head (freezes the division): $HEAD"

# --- The frozen division input ---------------------------------------------
#
# One weights file, identical everywhere. It only affects *balance* - coverage is
# guaranteed by the check, not by this file - but with identical weights the
# division itself is identical on every instance, which turns the check into a
# formality instead of a lottery. Behat never writes a step file (the *timing*
# file is the one the hooks rewrite), so this stays frozen for the whole run.

# The freeze directory is ours and stays root-owned (only Behat *reads* the
# weights); the run directory must belong to www-data, which is the user that
# writes the lists and the JUnit files into it.
prepare_dirs() {  # <container>
    dxroot "$1" mkdir -p "$FREEZE_DIR/ini" "$ART" >/dev/null 2>&1
    dxroot "$1" chown -R www-data:www-data "$ART" >/dev/null 2>&1
}
for idx in $(seq 0 $((N_INSTANCES - 1))); do prepare_dirs "$(container_of "${INSTANCES[$idx]}")"; done
in_instances "$HEAD" || prepare_dirs "$HEAD_CONTAINER"

# The two helpers live with the artifact they produce, so how the frozen input
# was made is part of the frozen input.
write_helpers() {  # <container> - freeze.php, the ini, and the two php helpers
    local c="$1"
    dxrootin "$c" sh -c "cat > $FREEZE_DIR/freeze.php" <<PHP
<?php
// Written by scripts/suite-run.sh. Freezes the input of Moodle's own feature
// division: every instance must weight the features the same way, or "part 3"
// is not the same part on two machines.
define('BEHAT_FEATURE_STEP_FILE', '$WEIGHTS');
PHP
    dxrootin "$c" sh -c "cat > $FREEZE_DIR/ini/zz-suite-run.ini" <<INI
; Written by scripts/suite-run.sh: put the freezing define on the ini scan path.
; A -d flag would not survive the 'php util.php' -> 'php util_single_run.php'
; chain init.php spawns; an environment variable does. (No backticks here: this
; heredoc is deliberately unquoted so that the path below is interpolated.)
auto_prepend_file=$FREEZE_DIR/freeze.php
INI
    # Regenerates the Behat configuration for the *whole* suite (the single-run
    # map). Needed twice: to make the reference list, and to walk every feature
    # when counting steps. Same code path the CLI uses for its cells.
    dxrootin "$c" sh -c "cat > $FREEZE_DIR/regen.php" <<'PHP'
<?php
define('CLI_SCRIPT', true);
define('CACHE_DISABLE_ALL', true);
require(getcwd() . '/config.php');
require_once($CFG->libdir . '/behat/lib.php');
require_once($CFG->libdir . '/behat/classes/behat_command.php');
require_once($CFG->libdir . '/behat/classes/behat_config_manager.php');
behat_config_manager::update_config_file();
PHP
    # The step-count file in the exact shape the core expects: path relative to
    # the docroot -> number of steps (same transformation as
    # print_update_step_output() in util_single_run.php).
    dxrootin "$c" sh -c "cat > $FREEZE_DIR/mksteps.php" <<'PHP'
<?php
$raw = file_get_contents($argv[1]);
$realroot = rtrim($argv[2], '/') . '/';
$steps = [];
$ignored = 0;
foreach (explode(PHP_EOL, $raw) as $line) {
    $line = trim($line);
    if ($line === '') { continue; }
    // Only real lines of the moodle_stepcount formatter: a dry run also prints
    // PHP notices on stdout, and counting those as features would give a
    // division nobody could explain.
    if (!preg_match('~^(/[^:]*\.feature)::([0-9]+)$~', $line, $m)) { $ignored++; continue; }
    $steps[str_replace($realroot, '', $m[1])] = (int)$m[2];
}
arsort($steps);
file_put_contents($argv[3], json_encode($steps, JSON_PRETTY_PRINT));
echo count($steps), " weighted feature(s)";
if ($ignored) { echo ", $ignored line(s) ignored"; }
PHP
    dxroot "$c" chmod -R a+rX "$FREEZE_DIR" >/dev/null 2>&1
}
for idx in $(seq 0 $((N_INSTANCES - 1))); do write_helpers "$(container_of "${INSTANCES[$idx]}")"; done
in_instances "$HEAD" || write_helpers "$HEAD_CONTAINER"

# Rebuilds the single-run map on the head and lists the whole suite through it.
# Why here and not later: init.php rewrites that same file with the last run it
# enables, so after the prep it holds one part, not the suite. (Measured on the
# farm: after `init.php --parallel=6 --fromrun=1 --torun=1` the file holds run
# 1's 23 features out of 136.)
head_regen() {
    dx "$HEAD_CONTAINER" sh -c "cd $HEAD_ROOT && php $FREEZE_DIR/regen.php" >/dev/null 2>&1 ||
        refuse "cannot regenerate the Behat configuration on the head '$HEAD'"
}

weights_sha() {  # <container>
    dx "$1" sh -c "test -f $WEIGHTS && sha256sum < $WEIGHTS | cut -d' ' -f1" 2>/dev/null | tr -d '\r'
}

# Reuse only if *every* instance already has a byte-identical file: a weights
# file that differs on one instance is the classic way to get two different
# divisions without anybody noticing.
weights_agree() {
    local first="" sha
    for idx in $(seq 0 $((N_INSTANCES - 1))); do
        sha=$(weights_sha "$(container_of "${INSTANCES[$idx]}")")
        [ -n "$sha" ] || return 1
        if [ -z "$first" ]; then first="$sha"; elif [ "$sha" != "$first" ]; then return 1; fi
    done
    printf '%s' "$first"
}

generate_weights() {
    local c="$HEAD_CONTAINER" out
    log "generating the frozen weights on '$HEAD' (step counts, dry run, no browser)"
    head_regen
    dxroot "$c" chmod 0644 "$WEIGHTS" >/dev/null 2>&1
    if ! dx "$c" sh -c "cd $HEAD_ROOT && php vendor/bin/behat --config $HEAD_BEHATMAP --suite='$SUITE' --dry-run --format=moodle_stepcount > /tmp/.suite-run-steps.raw 2>/tmp/.suite-run-steps.err"; then
        warn "the step count exited non-zero; its tail follows"
        dx "$c" sh -c "tail -5 /tmp/.suite-run-steps.err" >&2 || true
    fi
    out=$(dxroot "$c" php "$FREEZE_DIR/mksteps.php" /tmp/.suite-run-steps.raw "$HEAD_DOCROOT" "$WEIGHTS" 2>&1) ||
        refuse "cannot write the frozen weights on '$HEAD': $out"
    dxroot "$c" rm -f /tmp/.suite-run-steps.raw /tmp/.suite-run-steps.err >/dev/null 2>&1
    dxroot "$c" chmod 0444 "$WEIGHTS" >/dev/null 2>&1
    note "head: $out"
}

existing_sha=$(weights_agree) || existing_sha=""
if [ -n "$existing_sha" ] && [ "$REGEN_WEIGHTS" != 1 ]; then
    log "frozen weights: every instance already agrees, reusing ($WEIGHTS)"
else
    [ -n "$existing_sha" ] && note "the instances disagreed on the weights, or --regen-weights was asked: regenerating"
    generate_weights
    dx "$HEAD_CONTAINER" cat "$WEIGHTS" > "$WORKDIR/stepcount.json" 2>/dev/null ||
        refuse "the head did not write $WEIGHTS"
    [ -s "$WORKDIR/stepcount.json" ] || refuse "the head wrote an empty $WEIGHTS"
    # One file, copied to every instance: identity by construction, not by hope.
    for idx in $(seq 0 $((N_INSTANCES - 1))); do
        c=$(container_of "${INSTANCES[$idx]}")
        dxroot "$c" chmod 0644 "$WEIGHTS" >/dev/null 2>&1
        dxrootin "$c" sh -c "cat > $WEIGHTS" < "$WORKDIR/stepcount.json" ||
            refuse "cannot copy the frozen weights onto '${INSTANCES[$idx]}'"
        dxroot "$c" chmod 0444 "$WEIGHTS" >/dev/null 2>&1
    done
    log "frozen weights: one file, copied to $N_INSTANCES instance(s)"
fi

# --- The reference list: the whole suite, from the head ---------------------

log "reading the whole suite on '$HEAD' (dry run, no browser)"
head_regen
ref_status=0
dx "$HEAD_CONTAINER" sh -c "cd $HEAD_ROOT && php vendor/bin/behat --config $HEAD_BEHATMAP --suite='$SUITE'${TAGS:+ --tags='$TAGS'}${PROFILE:+ --profile='$PROFILE'} --dry-run --format=moodle_list --out=$ART/reference.list" || ref_status=$?
[ "$ref_status" = 0 ] || warn "the reference listing exited $ref_status (a dry run reports undefined steps that way)"
dx "$HEAD_CONTAINER" sh -c "test -s $ART/reference.list" ||
    refuse "the head '$HEAD' produced no reference list: there is nothing to compare the parts with"
dx "$HEAD_CONTAINER" cat "$ART/reference.list" | sort -u > "$WORKDIR/reference.list"
ref_count=$(wc -l < "$WORKDIR/reference.list" | tr -d ' ')
[ "$ref_count" -gt 0 ] || REFUSE_CODE=5 refuse "the suite '$SUITE' has no scenario at all on '$HEAD': a suite that runs nothing is not a success (R9)"
log "reference: $ref_count scenario(s) in suite '$SUITE' (kept at $ART/reference.list on '$HEAD')"

# --- Preparing the parts ----------------------------------------------------
#
# One init.php per instance, over its own range of runs. `--parallel` must be
# the same number everywhere: the division is computed as a function of it.
# Worth knowing: this writes parallel=<posts> into the instance's
# run_environment.json, so a different shape needs this command - or init.php -
# to be asked again.

if [ "$NO_PREP" = 1 ]; then
    log "prep skipped (--no-prep): the run maps already on disk are taken as they are"
else
    log "preparing the run maps (init.php --parallel=$POSTS, one call per instance, in parallel)"
    # One instance does not wait for another: the calls are independent and each
    # one costs about a minute, which is time the first test does not get back.
    PREP_PIDS=(); PREP_WHAT=()
    for idx in $(seq 0 $((N_INSTANCES - 1))); do
        name="${INSTANCES[$idx]}"
        from=$((idx * SLOTS_PER + 1)); to=$((from + SLOTS_PER - 1))
        [ "$to" -gt "$POSTS" ] && to=$POSTS
        [ "$from" -le "$POSTS" ] || break
        c=$(container_of "$name")
        # A run site that is not installed yet is installed here, and that takes
        # minutes: say it before it happens instead of looking stuck.
        dx "$c" sh -c "test -d ${DATAROOT_OF[$idx]}/behatrun$from" ||
            note "$name: no run site for run $from yet - init.php will install it (minutes)"
        dx "$c" sh -c "cd ${ROOT_OF[$idx]} && php ${DOCROOT_OF[$idx]}/admin/tool/behat/cli/init.php --parallel=$POSTS --fromrun=$from --torun=$to --disable-composer > $ART/init.log 2>&1" &
        PREP_PIDS+=("$!"); PREP_WHAT+=("$c|$name|$from-$to")
    done
    idx=0
    while [ "$idx" -lt "${#PREP_PIDS[@]}" ]; do
        if wait "${PREP_PIDS[$idx]}"; then
            note "$(printf '%s' "${PREP_WHAT[$idx]}" | cut -d'|' -f2): runs $(printf '%s' "${PREP_WHAT[$idx]}" | cut -d'|' -f3) ready"
        else
            name=$(printf '%s' "${PREP_WHAT[$idx]}" | cut -d'|' -f2)
            c=$(printf '%s' "${PREP_WHAT[$idx]}" | cut -d'|' -f1)
            REFUSE_CODE=4 refuse "init.php failed on '$name' - log: docker exec $c cat $ART/init.log"
        fi
        idx=$((idx + 1))
    done
fi

# --- The coverage check -----------------------------------------------------
#
# The gate of rule R5, and the reason this command can refuse to launch.
# `--dry-run --format=moodle_list` prints "<feature>:<line>" per scenario and
# opens no browser, so the whole check costs seconds. The parts must *tile* the
# suite: nothing missing, nothing twice.

log "coverage check: reading what each part would run (dry run, no browser)"
FC_PIDS=(); FC_NAME=(); FC_STATUS=()
for idx in $(seq 0 $((N_INSTANCES - 1))); do
    name="${INSTANCES[$idx]}"
    from=$((idx * SLOTS_PER + 1)); to=$((from + SLOTS_PER - 1))
    [ "$to" -gt "$POSTS" ] && to=$POSTS
    [ "$from" -le "$POSTS" ] || break
    c=$(container_of "$name")
    dx "$c" sh -c "cd ${ROOT_OF[$idx]} && php ${DOCROOT_OF[$idx]}/admin/tool/behat/cli/run.php --fromrun=$from --torun=$to --dry-run --format=moodle_list --out=$ART/forecast-run{run}.list --replace={run} --suite='$SUITE'${TAGS:+ --tags='$TAGS'}${PROFILE:+ --profile='$PROFILE'}" >"$WORKDIR/forecast-$name.log" 2>&1 &
    FC_PIDS+=("$!"); FC_NAME+=("$name")
done
idx=0
while [ "$idx" -lt "${#FC_PIDS[@]}" ]; do
    FC_STATUS[$idx]=0
    if wait "${FC_PIDS[$idx]}"; then :; else
        FC_STATUS[$idx]=1
        warn "the forecast on '${FC_NAME[$idx]}' exited non-zero (tail below)"
        tail -5 "$WORKDIR/forecast-${FC_NAME[$idx]}.log" >&2
    fi
    idx=$((idx + 1))
done

: > "$WORKDIR/parts.raw"
missing_parts=""
instance_index() {  # <name> -> index in INSTANCES
    local k=0 n
    for n in "${INSTANCES[@]}"; do
        [ "$n" = "$1" ] && { printf '%s\n' "$k"; return 0; }
        k=$((k + 1))
    done
    return 1
}
for i in $(seq 1 "$POSTS"); do
    name="${PART_INSTANCE[$((i - 1))]}"
    c=$(container_of "$name")
    if ! dx "$c" sh -c "test -f $ART/forecast-run$i.list"; then
        # No file has two very different meanings, and Behat does not tell them
        # apart by itself: a part whose filter matches nothing writes no file and
        # exits 0 (measured 15/10/2026), while a part that could not read its run
        # map exits non-zero. Only the second one is a broken division.
        if [ "${FC_STATUS[$(instance_index "$name")]}" = 0 ]; then
            note "part $i on $name (run $i): no scenario matches the filter - the part has nothing to run"
        else
            missing_parts="$missing_parts $i"
            note "part $i on $name (run $i): NO scenario list, and the forecast failed"
        fi
        continue
    fi
    dx "$c" cat "$ART/forecast-run$i.list" >> "$WORKDIR/parts.raw"
    scenarios=$(dx "$c" cat "$ART/forecast-run$i.list" | sort -u | wc -l | tr -d ' ')
    features=$(dx "$c" sh -c "sed 's/:.*//' $ART/forecast-run$i.list | sort -u | wc -l" | tr -d ' ')
    note "part $i on $name (run $i): $scenarios scenario(s) over $features feature(s)"
done

[ -z "$missing_parts" ] ||
    REFUSE_CODE=5 refuse "no scenario list for part(s):$missing_parts - no run map, or the instance did not answer. Nothing was launched."

sort -u "$WORKDIR/parts.raw" > "$WORKDIR/union.list"
union_count=$(wc -l < "$WORKDIR/union.list" | tr -d ' ')
raw_count=$(wc -l < "$WORKDIR/parts.raw" | tr -d ' ')
dups=$(sort "$WORKDIR/parts.raw" | uniq -d | sort -u)
dup_count=$(printf '%s\n' "$dups" | grep -c .)
# comm: -23 keeps what is only in the first file, -13 what is only in the
# second. First file is the union, so "only in the union" is a scenario the
# parts would run although the suite has no such scenario (a doubled or a foreign
# feature), and "only in the reference" is one the suite has and no part would
# run (the gap the whole check exists for).
extra=$(comm -23 "$WORKDIR/union.list" "$WORKDIR/reference.list")
missing=$(comm -13 "$WORKDIR/union.list" "$WORKDIR/reference.list")
missing_count=$(printf '%s\n' "$missing" | grep -c .)
extra_count=$(printf '%s\n' "$extra" | grep -c .)

log "coverage: union of the $POSTS part(s) = $union_count scenario(s) ($raw_count entries), reference $ref_count"
[ "$union_count" -gt 0 ] ||
    REFUSE_CODE=5 refuse "the union of the parts is empty: a suite that runs zero scenarios is not a success (R9). Nothing was launched."

if [ "$dup_count" != 0 ] || [ "$missing_count" != 0 ] || [ "$extra_count" != 0 ]; then
    {
        printf '[suite-run] refused: the parts do not add up to the suite. Nothing was launched.\n'
        printf '  reference ($HEAD, suite %s): %s scenario(s)\n' "$SUITE" "$ref_count"
        printf '  union of the %s part(s): %s scenario(s)\n' "$POSTS" "$union_count"
        # At most 25 lines per category, but never a list that looks complete
        # when it is not: the count is the count.
        show_list "$dup_count" "scenario(s) would run TWICE" "$dups"
        show_list "$missing_count" "scenario(s) of the suite would NOT run" "$missing"
        show_list "$extra_count" "scenario(s) would run that are not in the suite" "$extra"
        printf '  The instances must carry the same code - same version, same plugins in the same paths (R5).\n'
        printf '  The lists are on each instance in %s/ .\n' "$ART"
    } >&2
    exit 5
fi
log "coverage OK: the parts tile the suite exactly ($union_count scenario(s), none missing, none doubled)"

if [ "$CHECK_ONLY" = 1 ]; then
    log "--check: stopping here, nothing was launched"
    exit 0
fi

# --- Launching the parts ----------------------------------------------------
#
# One run.php per instance over its own range of runs; run.php starts those runs
# side by side inside the container. Not one command per slot, on purpose:
# when it ends, run.php removes the site symlinks of *all* runs
# (behat_config_manager::drop_parallel_site_links), so two independent
# invocations on one instance would tear down each other's `behatrunN` links
# while the other part is still browsing.
#
# Artifacts, absolute paths inside the container: run.php changes the working
# directory between its branches, so a relative --out would land elsewhere.
#   $ART/part-<from>.log            the whole output of that instance's run.php
#   $ART/part-<from>.exit           its exit code
#   $ART/junit/run<run>/            JUnit XML, one file per suite (<suite>.xml)
#   $ART/executed-run<run>.list     the scenarios that really ran (moodle_list)

log "launching $POSTS part(s) on $N_INSTANCES instance(s)"
PIDS=(); PID_NAME=()
for idx in $(seq 0 $((N_INSTANCES - 1))); do
    name="${INSTANCES[$idx]}"
    c=$(container_of "$name")
    from=$((idx * SLOTS_PER + 1)); to=$((from + SLOTS_PER - 1))
    [ "$to" -gt "$POSTS" ] && to=$POSTS
    [ "$from" -le "$POSTS" ] || break
    # mkdir runs as root, so the run directory must be handed back to www-data
    # here: Behat writes <suite>.xml into it, and a root-owned directory makes
    # the whole run die on "Failed to open stream".
    for r in $(seq "$from" "$to"); do dxroot "$c" mkdir -p "$ART/junit/run$r" >/dev/null 2>&1; done
    dxroot "$c" chown -R www-data:www-data "$ART" >/dev/null 2>&1
    log "job on $name: runs $from..$to"
    note "log: docker exec -u www-data $c tail -f $ART/part-$from.log"
    dx "$c" sh -c "cd ${ROOT_OF[$idx]} && php ${DOCROOT_OF[$idx]}/admin/tool/behat/cli/run.php --fromrun=$from --torun=$to --suite='$SUITE'${TAGS:+ --tags='$TAGS'}${PROFILE:+ --profile='$PROFILE'} --format=junit --out=$ART/junit/run{run}/ --replace={run} --format=moodle_list --out=$ART/executed-run{run}.list > $ART/part-$from.log 2>&1; rc=\$?; echo \$rc > $ART/part-$from.exit; exit \$rc" &
    PIDS+=("$!"); PID_NAME+=("$name")
done

# Waiting is the point: the artifacts must be there when the command returns.
started=$(date +%s)
failed=""
idx=0
while [ "$idx" -lt "${#PIDS[@]}" ]; do
    wait "${PIDS[$idx]}" || failed="$failed ${PID_NAME[$idx]}"
    idx=$((idx + 1))
done
log "all parts finished in $(( $(date +%s) - started ))s"
[ -z "$failed" ] || warn "run.php reported failures on:$failed"

# --- What really happened ---------------------------------------------------

: > "$WORKDIR/executed.raw"
for idx in $(seq 0 $((N_INSTANCES - 1))); do
    name="${INSTANCES[$idx]}"
    c=$(container_of "$name")
    from=$((idx * SLOTS_PER + 1)); to=$((from + SLOTS_PER - 1))
    [ "$to" -gt "$POSTS" ] && to=$POSTS
    [ "$from" -le "$POSTS" ] || break
    rc=$(dx "$c" cat "$ART/part-$from.exit" 2>/dev/null | tr -d '\r')
    printf '    %s (runs %s-%s): run.php exit %s\n' "$name" "$from" "$to" "${rc:-<no exit code>}"
    for r in $(seq "$from" "$to"); do
        n_executed=0
        if dx "$c" sh -c "test -s $ART/executed-run$r.list"; then
            dx "$c" cat "$ART/executed-run$r.list" >> "$WORKDIR/executed.raw"
            n_executed=$(dx "$c" cat "$ART/executed-run$r.list" | sort -u | wc -l | tr -d ' ')
        fi
        xml=$(dx "$c" sh -c "ls $ART/junit/run$r/*.xml 2>/dev/null | head -1")
        if [ -n "$xml" ]; then
            totals=$(dx "$c" cat "$xml" | awk '
                /<testsuite / { for (i = 1; i <= NF; i++) {
                        if ($i ~ /^tests=/)    { gsub(/[^0-9]/, "", $i); t += $i }
                        if ($i ~ /^failures=/) { gsub(/[^0-9]/, "", $i); f += $i }
                        if ($i ~ /^errors=/)   { gsub(/[^0-9]/, "", $i); e += $i }
                    } }
                END { printf "%d %d %d", t, f, e }')
            set -- $totals
            printf '        run %s: %s scenario(s) listed, JUnit %s -> %s tests, %s failures, %s errors\n' \
                "$r" "$n_executed" "$(basename "$xml")" "$1" "$2" "$3"
        else
            printf '        run %s: %s scenario(s) listed, but no JUnit file in %s/junit/run%s/\n' "$r" "$n_executed" "$ART" "$r"
        fi
    done
done

sort -u "$WORKDIR/executed.raw" > "$WORKDIR/executed.list"
exec_count=$(wc -l < "$WORKDIR/executed.list" | tr -d ' ')
exec_missing=$(comm -23 "$WORKDIR/reference.list" "$WORKDIR/executed.list")
exec_missing_count=$(printf '%s\n' "$exec_missing" | grep -c .)
log "executed: $exec_count of $ref_count scenario(s) of the suite ran"
if [ "$exec_missing_count" != 0 ]; then
    warn "$exec_missing_count scenario(s) of the suite did NOT run (first 10):"
    printf '%s\n' "$exec_missing" | head -10 >&2
fi

if [ -n "$COLLECT" ]; then
    # Counted on both sides: a copy that quietly brings one file out of seven is
    # worse than no copy, because it looks like a result.
    mkdir -p "$COLLECT" || refuse "cannot create $COLLECT"
    for name in "${INSTANCES[@]}"; do
        c=$(container_of "$name")
        want=$(dx "$c" sh -c "find $ART -type f | wc -l" | tr -d ' ')
        if ! "$DOCKER" cp "$c:$ART/." "$COLLECT/$name/" >/dev/null 2>&1; then
            warn "could not collect the artifacts of '$name'"
            continue
        fi
        got=$(find "$COLLECT/$name" -type f 2>/dev/null | wc -l | tr -d ' ')
        if [ "$got" = "$want" ]; then
            note "collected $name -> $COLLECT/$name/ ($got file(s))"
        else
            warn "collected $got of $want file(s) from '$name' - look at $COLLECT/$name/"
        fi
    done
fi

log "artifacts (inside the containers): $ART/ - reference, forecasts, executed lists, logs, JUnit"
note "read them with: docker exec <container> ls -R $ART/"

if [ -n "$failed" ] || [ "$exec_missing_count" != 0 ]; then
    printf '[suite-run] finished with problems: failed instances:%s, scenarios that did not run: %s\n' \
        "${failed:- none}" "$exec_missing_count" >&2
    exit 1
fi
log "done: every part ran and the coverage is complete"
exit 0
