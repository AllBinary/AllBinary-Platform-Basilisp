#!/usr/bin/env bash

# Checks the Basilisp files the Basilisp converter (the Clojure converter output as .lpy) generated with Basilisp (a
# Clojure-compatible Lisp on CPython) and planned_language_build/basilisp/jcheck.lpy: the hand written runtime is loaded,
# every namespace of the dependencies (META-INF/basilisp/src of their jars) and of this project is declared (Java classes
# refer to each other in cycles), every file of this project is compiled and loaded (Basilisp compiles every form: an
# unresolved symbol or a missing var of a declared namespace fails it), the dependencies are loaded and every static
# initializer of this project runs. Only this project's errors fail it (a class of an optional dependency, which Maven
# does not add transitively, gets stubs like Clojure). This project's sources are written to <output>/src.
# Tier 3: an exception a static initializer leaves is reported ("Basilisp static initializer X left exception <class>",
# every such line is echoed to the Maven log) and reset, not an error; the check fails when the final count line
# "Basilisp static initializers run: N (K left an exception)" is missing.
# Arguments: source_dir output_dir object_dir dependency_dir runtime_dir compiler "flags" artifactId fail_on_error
# The compiler is python.exe (BASILISP_PYTHON in the environment overrides it); the flags are the folder Basilisp is
# installed in (pip --target), given to Python as PYTHONPATH.

set -uo pipefail

export PATH="/usr/local/bin:/usr/bin:/bin:$PATH"

source_dir="$(cygpath -u "$1")"
output_dir="$(cygpath -u "$2")"
object_dir="$(cygpath -u "$3")"
dependency_dir="$(cygpath -u "$4")"
runtime_dir="$(cygpath -u "$5")"
compiler="$(cygpath -u "${BASILISP_PYTHON:-$6}")"
basilisp_home="${7:-C:/basilisp}"
artifact="$8"
fail_on_error="${9:-true}"
jcheck="G:/mnt/bc/mydev/work/allbinary_src/JavaAsXmlToLanguageLibraryM/planned_language_build/basilisp/jcheck.lpy"

if [ ! -d "$source_dir" ]; then
    echo "No Basilisp sources: $source_dir"
    exit 0
fi

if [ ! -x "$compiler" ]; then
    echo "Python not found: $compiler" >&2
    exit 1
fi

rm -rf "$output_dir" "$object_dir"
mkdir -p "$output_dir/src" "$object_dir"
cp -R "$source_dir/." "$output_dir/src/"
files="$(find "$source_dir" -type f -name '*.lpy' | wc -l)"
echo "Basilisp files: $files"

# A deep project folder plus a deep package can pass the Windows 260 character path limit, so the check runs in a short
# temporary copy
short_tree="$(mktemp -d /tmp/basilispXXXXXX)"
trap 'rm -rf "$short_tree"' EXIT
mkdir -p "$short_tree/runtime" "$short_tree/dependencies" "$short_tree/project"
cp -R "$runtime_dir/." "$short_tree/runtime/"
if [ -d "$dependency_dir/src" ]; then
    cp -R "$dependency_dir/src/." "$short_tree/dependencies/"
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
output="$(PYTHONPATH="$basilisp_home" PYTHONDONTWRITEBYTECODE=1 "$compiler" -c "import sys; from basilisp.cli import invoke_cli; invoke_cli(sys.argv[1:])" run "$(cygpath -w "$jcheck")" "$(cygpath -w "$short_tree/runtime")" "$(cygpath -w "$short_tree/dependencies")" "$(cygpath -w "$short_tree/project")" 2>&1 < /dev/null)"
status=$?
# Windows Python writes CRLF line ends
output="$(printf %s "$output" | tr -d '\r')"
echo "$output" | grep -E '^jcheck' | head -200
# Every exception a static initializer left (reported and reset, Tier 3) reaches the Maven log, then the count line
echo "$output" | grep -E '^Basilisp static initializer .* left exception '
counted="$(echo "$output" | grep -E '^Basilisp static initializers run: [0-9]+ \([0-9]+ left an exception\)$' | tail -1)"
echo "${counted:-Basilisp static initializer count line missing}"
summary="$(echo "$output" | grep -E '^jcheck errors: ' | tail -1)"
if [ "$status" = "0" ] && [ "$summary" = "jcheck errors: 0" ] && [ -n "$counted" ]; then
    echo "Basilisp checked: $artifact ($files files)"
    exit 0
fi
echo "$output" | grep -v -E '^jcheck' | tail -30
echo "Basilisp build failed: $artifact (exit $status)" >&2
if [ "$fail_on_error" = "true" ]; then
    exit 1
fi
exit 0
