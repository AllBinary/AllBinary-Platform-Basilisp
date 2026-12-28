#!/usr/bin/env bash

# Checks the Basilisp files the Basilisp converter (the Clojure converter output as .lpy) generated with Basilisp (a
# Clojure-compatible Lisp on CPython; python.exe is a native Windows program without Cygwin DLLs) and
# planned_language_build/basilisp/jcheck.lpy: the hand written runtime is loaded, ONE copy of every dependency file is
# chosen, every namespace of the dependencies and of this project is declared (Java classes refer to each other in
# cycles), the dependencies and every file of this project are compiled and loaded (Basilisp compiles every form: an
# unresolved symbol or a missing var of a declared namespace fails it) and every static initializer of this project runs
# (every ns form: a member class is a second ns form in its outer class's file). Only this project's errors fail it (a
# class of an optional dependency, which Maven does not add transitively, gets stubs like Clojure).
# Tier 3: an exception a static initializer leaves is reported ("Basilisp static initializer X left exception <class>
# (message)", every such line is echoed to the Maven log) and reset, not an error. A Python error that stands for no Java
# exception (TypeError, AttributeError, NameError...) is an init error.
# Basilisp integration s1 (2026-12-27, port of the Jolt s2 / ClojureScript s1 contract): the check always runs and always
# fails the module (fail_on_error is ignored). jcheck gets a random key; the last four non-empty lines of its output must
# be exactly the count line "Basilisp static initializers run: N (K left an exception)", "jcheck init errors: 0", the
# coverage line "Basilisp coverage: T namespaces, T loaded, N static initializers, N run" (every project namespace
# loaded, every initializer run) and the key line "Basilisp static initializers key: <key>", with K = the reset lines and
# N = the project namespaces that have a static initializer (jcheck.lpy counts their jclinit-state defs). A timeout fails
# it: the whole check runs under BASILISP_RUN_TIMEOUT (default 10800 s: the SWT module (787 files) passed 3600 s in d2).
# Dependencies: each dependency jar carries its files under META-INF/basilisp/modules/<artifactId>/ (this script writes
# them); jcheck.lpy chooses ONE copy of a file several modules have by the Java class path order of this module's Java
# counterpart (java-classpath-order.txt in the module folder), the superset rule for language-only duplicates; a missing
# order file, an unusable one or a dependency file without a module copy (old jar layout) fails the module ("Basilisp
# duplicate fallback: ...").
# This project's sources are written to <output>/src and again to <output>/modules/<artifactId>.
# Arguments: source_dir output_dir object_dir dependency_dir runtime_dir compiler "flags" artifactId fail_on_error
# The compiler is python.exe (BASILISP_PYTHON in the environment overrides it); the flags are the folder Basilisp is
# installed in (pip --target), given to Python as PYTHONPATH. BASILISP_PLB in the environment overrides the folder of
# jcheck.lpy.

set -uo pipefail

export PATH="/usr/local/bin:/usr/bin:/bin:$PATH"
export LC_ALL=C

source_dir="$(cygpath -u "$1")"
output_dir="$(cygpath -u "$2")"
object_dir="$(cygpath -u "$3")"
dependency_dir="$(cygpath -u "$4")"
runtime_dir="$(cygpath -u "$5")"
compiler="$(cygpath -u "${BASILISP_PYTHON:-$6}")"
basilisp_home="${7:-C:/basilisp}"
artifact="$8"
plb="${BASILISP_PLB:-G:/mnt/bc/mydev/work/allbinary_src/JavaAsXmlToLanguageLibraryM/planned_language_build/basilisp}"
jcheck="$plb/jcheck.lpy"
run_timeout="${BASILISP_RUN_TIMEOUT:-10800}"

if [ ! -d "$source_dir" ]; then
    echo "No Basilisp sources: $source_dir"
    exit 0
fi

failed() {
    echo "Basilisp build failures: $1"
    echo "Basilisp build failed: $artifact" >&2
    exit 1
}

[ -x "$compiler" ] || failed "Python not found: $compiler"
[ -f "$jcheck" ] || failed "jcheck.lpy not found: $jcheck"

rm -rf "$output_dir" "$object_dir"
mkdir -p "$output_dir/src" "$output_dir/modules/$artifact" "$object_dir"
cp -R "$source_dir/." "$output_dir/src/"
cp -R "$source_dir/." "$output_dir/modules/$artifact/"
files="$(find "$source_dir" -type f -name '*.lpy' | wc -l)"
echo "Basilisp files: $files"

# The order file of THIS module: <module folder>/java-classpath-order.txt, module folder = the parent of target
# (object_dir = <module>/target/basilisp-objects; the sources may live in a sibling folder)
module_dir="$(dirname "$(dirname "$object_dir")")"
order_file="$module_dir/java-classpath-order.txt"
echo "Basilisp order file: $( [ -f "$order_file" ] && echo own || echo missing ) $order_file"

# A deep project folder plus a deep package can pass the Windows 260 character path limit, so the check runs in a short
# temporary copy
short_tree="$(mktemp -d /tmp/basilispXXXXXX)"
trap 'rm -rf "$short_tree"' EXIT
mkdir -p "$short_tree/runtime" "$short_tree/modules" "$short_tree/project" "$short_tree/depsrc"
cp -R "$runtime_dir/." "$short_tree/runtime/"
if [ -d "$dependency_dir/modules" ]; then
    cp -R "$dependency_dir/modules/." "$short_tree/modules/"
fi
# A dependency file outside modules/ that no module copy has is a jar from before the per-module layout: jcheck.lpy fails it
if [ -d "$dependency_dir/src" ]; then
    cp -R "$dependency_dir/src/." "$short_tree/depsrc/"
fi
cp -R "$source_dir/." "$short_tree/project/"

# Tier 3 speed (2026-12-09): the dependency and runtime files are loaded through jcheck.lpy's bytecode cache
# (BASILISP_JCHECK_CACHE, keyed by the SHA-256 of each file plus the Python and Basilisp versions and every runtime file;
# project files are always compiled) in cygwin /tmp/basilisp-jcheck-cache. BASILISP_CACHE=false turns it off; a
# BASILISP_JCHECK_CACHE given in the environment is used as it is.
if [ -z "${BASILISP_JCHECK_CACHE+x}" ]; then
    if [ "${BASILISP_CACHE:-true}" = "false" ]; then
        export BASILISP_JCHECK_CACHE=""
    else
        mkdir -p /tmp/basilisp-jcheck-cache
        export BASILISP_JCHECK_CACHE="$(cygpath -w /tmp/basilisp-jcheck-cache)"
    fi
fi

key="$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')"

output="$(PYTHONPATH="$basilisp_home" PYTHONDONTWRITEBYTECODE=1 PYTHONUTF8=1 timeout -k 10 "$run_timeout" "$compiler" -c "import sys; from basilisp.cli import invoke_cli; invoke_cli(sys.argv[1:])" \
    run "$(cygpath -w "$jcheck")" "$(cygpath -w "$short_tree/runtime")" "$(cygpath -w "$short_tree/modules")" \
    "$(cygpath -w "$short_tree/project")" "$(cygpath -w "$order_file")" "$key" "$(cygpath -w "$short_tree/depsrc")" 2>&1 < /dev/null)"
status=$?
# Windows Python writes CRLF line ends
output="${output//$'\r'/}"
printf '%s\n' "$output" > "$object_dir/basilisp.out"
echo "$output" | grep -E '^(jcheck|Basilisp duplicate)' | grep -v -E '^jcheck (expected|errors|init errors)' | head -300
# Every exception a static initializer left (reported and reset, Tier 3) reaches the Maven log
echo "$output" | grep -E '^Basilisp static initializer [^ ]+ left exception '

failures=()
fallbacks="$(echo "$output" | grep -c -E '^Basilisp duplicate fallback')"
[ "$fallbacks" != "0" ] && failures+=("$fallbacks duplicate fallbacks")
{ [ "$status" = "124" ] || [ "$status" = "137" ]; } && failures+=("timeout after $run_timeout s")
[ "$status" != "0" ] && failures+=("jcheck exit $status")
summary="$(echo "$output" | grep -E '^jcheck errors: ' | tail -1)"
[ "$summary" = "jcheck errors: 0" ] || failures+=("jcheck summary '${summary:-missing}'")
resets="$(echo "$output" | grep -c -E '^Basilisp static initializer [^ ]+ left exception ')"
mapfile -t last_four < <(echo "$output" | grep -v '^[[:space:]]*$' | tail -4)
expected="$(echo "$output" | grep -E '^jcheck expected static initializers: [0-9]+ of [0-9]+ namespaces$' | tail -1)"
echo "${expected:-jcheck expected static initializers line missing}"
coverage=""
initializers=""
left=""
if [ -z "$expected" ]; then
    failures+=("no expected initializer line")
elif [ "${#last_four[@]}" -ne 4 ] || [ "${last_four[3]}" != "Basilisp static initializers key: $key" ]; then
    failures+=("key line missing or not the last line")
elif [ "${last_four[1]}" != "jcheck init errors: 0" ]; then
    failures+=("init errors line '${last_four[1]}'")
elif ! [[ "${last_four[0]}" =~ ^Basilisp\ static\ initializers\ run:\ ([0-9]+)\ \(([0-9]+)\ left\ an\ exception\)$ ]]; then
    failures+=("count line missing or not the last but three line")
else
    initializers="${BASH_REMATCH[1]}"
    left="${BASH_REMATCH[2]}"
    [[ "$expected" =~ ^jcheck\ expected\ static\ initializers:\ ([0-9]+)\ of\ ([0-9]+)\ namespaces$ ]]
    want="${BASH_REMATCH[1]}"
    namespaces="${BASH_REMATCH[2]}"
    [ "$left" != "$resets" ] && failures+=("count line says $left left an exception, $resets reset lines")
    [ "$initializers" != "$want" ] && failures+=("count line says $initializers initializers, the project has $want")
    coverage="Basilisp coverage: $namespaces namespaces, $namespaces loaded, $want static initializers, $want run"
    [ "${last_four[2]}" = "$coverage" ] || failures+=("coverage line '${last_four[2]}' is not '$coverage'")
fi
echo "${summary:-jcheck errors line missing}"
[ -n "${last_four[0]:-}" ] && echo "${last_four[0]}"

if [ "${#failures[@]}" -gt 0 ]; then
    echo "$output" | grep -v -E '^(jcheck|Basilisp)' | tail -30
    failed "$(IFS=';'; echo "${failures[*]}")"
fi
echo "$coverage"
echo "Basilisp static initializers key ok: $artifact"
echo "Basilisp checked: $artifact ($files files, $initializers static initializers, $left left an exception)"
exit 0
