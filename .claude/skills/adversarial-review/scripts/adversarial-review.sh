#!/usr/bin/env bash
# Deterministic half of the adversarial-review skill: fix the review scope, build a disposable copy of the
# reviewed code, and run proof tests in it, so the repo itself is never modified. The attack and refute
# stages are subagents driven by SKILL.md.
#
# Usage: adversarial-review.sh <command> [args]
#   scope [target]            fix what is reviewed and write its diff                      -> SCOPE_OK ... diff=<file>
#                             target: (none) uncommitted changes vs HEAD, untracked files included
#                                     branch     everything since the merge-base with the default branch, uncommitted too
#                                     <rev>      one commit (vs its parent)
#                                     <a>..<b>   a range; <a>...<b> diffs from their merge-base
#   tree                      copy the reviewed state (working tree or <b>) to a sandbox    -> TREE_OK <dir>
#   proof-new <module> <pkg.ClassTest>
#                             create a proof test stub next to the sandbox (it won't compile until written)
#                                                                                           -> PROOF_NEW <file>
#   prove <file>              copy that one proof into the sandbox, run it with ./mvnw, take it out again:
#                               PROOF_RED   the test fails: the defect is real
#                               PROOF_GREEN the test passes: the scenario does not fail
#                               PROOF_ERROR it doesn't compile or didn't run: fix it and prove again, or drop it
#   drop <file>               delete a proof that can't be made to run                      -> DROP_OK
#   cleanup                   delete the sandbox and state, check the repo is as scope found it
#                                                                                           -> CLEANUP_OK repo-unchanged
#
# State lives outside the repo (never committed, never indexed by the IDE): ~/.cache/adversarial-review/<project>/

set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
cd "$PROJECT_DIR"

if [[ -z "${JAVA_HOME:-}" && -x /usr/libexec/java_home ]]; then
  JAVA_HOME="$(/usr/libexec/java_home -v 25 2>/dev/null || true)"
fi
export JAVA_HOME

die()  { echo "ERROR: $*" >&2; exit 1; }
info() { echo "==> $*"; }

[[ -f pom.xml ]] || die "run from the Maven project root (no pom.xml in $PROJECT_DIR)"
git rev-parse --git-dir >/dev/null 2>&1 || die "not a git repository: $PROJECT_DIR"

STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/adversarial-review/$(basename "$PROJECT_DIR")-$(printf %s "$PROJECT_DIR" | cksum | cut -d' ' -f1)"
TREE="$STATE_DIR/tree"
PROOF_SRC="$STATE_DIR/proof-src"
# Noise that is never worth attacking: lockfiles, and the VS Code upgrade extension's own files (see CLAUDE.md).
EXCLUDES=(':(exclude,glob)**/package-lock.json' ':(exclude).github/modernize')

status_snapshot() { git status --porcelain=v1 -uall; }

default_branch() {
  local b
  b="$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  [[ -n "$b" ]] && { echo "$b"; return; }
  for b in main master; do git rev-parse -q --verify "$b^{commit}" >/dev/null && { echo "$b"; return; }; done
  die "no default branch found (tried origin/HEAD, main, master)"
}

commit_of() { git rev-parse -q --verify "$1^{commit}" 2>/dev/null || die "not a commit: $1"; }

load_scope() {
  [[ -f "$STATE_DIR/scope.env" ]] || die "no scope yet: run 'scope [target]' first"
  # shellcheck source=/dev/null
  source "$STATE_DIR/scope.env"
}

cmd_scope() {
  local target="${1:-}" base head label
  case "$target" in
    ""|working) base="$(commit_of HEAD)"; head=WORKTREE; label="uncommitted changes vs HEAD" ;;
    branch)     local main; main="$(default_branch)"
                base="$(git merge-base "$main" HEAD)" || die "no merge-base between $main and HEAD"
                head=WORKTREE; label="branch since $main (uncommitted included)" ;;
    *...*)      local a="${target%%...*}" b="${target##*...}"
                base="$(git merge-base "$(commit_of "$a")" "$(commit_of "$b")")" || die "no merge-base for $target"
                head="$(commit_of "$b")"; label="$target" ;;
    *..*)       base="$(commit_of "${target%%..*}")"; head="$(commit_of "${target##*..}")"; label="$target" ;;
    *)          head="$(commit_of "$target")"
                base="$(git rev-parse -q --verify "$head^" 2>/dev/null)" || die "$target has no parent to diff against"
                label="commit $(git log -1 --format='%h %s' "$head")" ;;
  esac

  rm -rf "$STATE_DIR"; mkdir -p "$STATE_DIR/proofs"
  local diff="$STATE_DIR/diff.patch"
  if [[ "$head" == WORKTREE ]]; then
    git -c core.safecrlf=false diff --no-color --no-ext-diff "$base" -- . "${EXCLUDES[@]}" >"$diff"
    # Untracked files are part of the change too: append them as new-file diffs.
    while IFS= read -r -d '' f; do
      git -c core.safecrlf=false diff --no-color --no-ext-diff --no-index -- /dev/null "$f" >>"$diff" || true   # exits 1 when it differs
    done < <(git ls-files -z --others --exclude-standard -- . "${EXCLUDES[@]}")
  else
    git -c core.safecrlf=false diff --no-color --no-ext-diff "$base" "$head" -- . "${EXCLUDES[@]}" >"$diff"
  fi
  [[ -s "$diff" ]] || { rm -rf "$STATE_DIR"; die "nothing to review: $label has no changes"; }

  {
    printf 'TARGET=%q\nLABEL=%q\nBASE=%q\nHEAD_REV=%q\n' "$target" "$label" "$base" "$head"
  } >"$STATE_DIR/scope.env"
  status_snapshot >"$STATE_DIR/status.before"

  # Per-file +/- counts, counted inside hunks only (a removed "-- comment" line must not look like a header).
  local stats
  stats="$(awk '
    /^diff --git /{ f=$NF; sub(/^b\//, "", f); if (!(f in seen)) { seen[f]=1; order[++n]=f }; inhunk=0; next }
    /^Binary files /{ bin[f]=1; next }
    /^@@/{ inhunk=1; next }
    inhunk && /^\+/{ a[f]++; ta++ }
    inhunk && /^-/{ d[f]++; td++ }
    END {
      printf "files=%d +%d -%d\n", n, ta, td
      for (i=1; i<=n; i++) { f=order[i]; printf "  +%-4d -%-4d %s%s\n", a[f], d[f], f, (f in bin) ? "  (binary)" : "" }
    }' "$diff")"
  local headshow="working-tree"; [[ "$head" != WORKTREE ]] && headshow="${head:0:7}"
  echo "SCOPE_OK target=\"$label\" base=${base:0:7} head=$headshow $(head -1 <<<"$stats") diff=$diff"
  tail -n +2 <<<"$stats"
}

cmd_tree() {
  load_scope
  rm -rf "$TREE"; mkdir -p "$TREE"
  if [[ "$HEAD_REV" == WORKTREE ]]; then
    # Tracked + untracked, not ignored (so no target/ or node_modules/); skip tracked files deleted in the change.
    git ls-files -z -co --exclude-standard \
      | while IFS= read -r -d '' f; do [[ -e "$f" || -L "$f" ]] && printf '%s\0' "$f"; done \
      | tar --null -T - -cf - | tar -xf - -C "$TREE"
  else
    git archive "$HEAD_REV" | tar -xf - -C "$TREE"
  fi
  [[ -x "$TREE/mvnw" ]] || die "sandbox has no executable mvnw: $TREE"
  echo "TREE_OK $TREE"
}

cmd_proof_new() {
  [[ $# -eq 2 ]] || die "usage: proof-new <module> <package.ClassNameTest>"
  local module="$1" fqcn="$2"
  [[ -d "$TREE" ]] || die "no sandbox: run 'tree' first"
  [[ -f "$TREE/$module/pom.xml" ]] || die "no module '$module' in the sandbox (modules: $(cd "$TREE" && ls -d */pom.xml 2>/dev/null | cut -d/ -f1 | tr '\n' ' '))"
  [[ "$fqcn" =~ ^([a-z_][a-z0-9_]*\.)+[A-Z][A-Za-z0-9_]*Test$ ]] \
    || die "class must be package-qualified and end in Test (Surefire's default include), e.g. com.example.AdvProof1Test"
  local pkg="${fqcn%.*}" cls="${fqcn##*.}" rel
  rel="$module/${pkg//.//}/$cls.java"
  [[ -e "$PROOF_SRC/$rel" || -e "$TREE/$module/src/test/java/${pkg//.//}/$cls.java" ]] \
    && die "$fqcn already exists in module $module: pick another class name"
  # Written outside the module's sources: prove copies in only the proof it runs, so a broken proof
  # can never stop another one from compiling.
  mkdir -p "$(dirname "$PROOF_SRC/$rel")"
  cat >"$PROOF_SRC/$rel" <<EOF
package $pkg;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

// Proof test, sandbox only (deleted by cleanup). It asserts the CORRECT behaviour for one finding's failure
// scenario: RED (fails) = the defect is real, GREEN (passes) = the scenario does not fail.
class $cls {

    @Test
    void scenario() throws Exception {
        WRITE_THE_PROOF_HERE; // call the real code with the scenario's inputs, assert the expected result
    }
}
EOF
  echo "PROOF_NEW $PROOF_SRC/$rel"
}

proof_file_check() {
  local file="$1"
  [[ -f "$file" ]] || die "no such proof file: $file"
  case "$(realpath "$file")" in "$(realpath "$PROOF_SRC")"/*) ;; *) die "proof file must be one proof-new created, under $PROOF_SRC" ;; esac
}

cmd_prove() {
  [[ $# -eq 1 ]] || die "usage: prove <proof file from proof-new>"
  local file="$1"; proof_file_check "$file"
  [[ -d "$TREE" ]] || die "no sandbox: run 'tree' first"
  local rel module cls pkg pkgdir
  rel="$(realpath --relative-to="$PROOF_SRC" "$file")"; module="${rel%%/*}"
  pkgdir="$(dirname "${rel#*/}")"; cls="$(basename "$file" .java)"
  pkg="$(sed -n 's/^package \([a-zA-Z0-9_.]*\);.*/\1/p' "$file" | head -1)"
  [[ "$pkg" == "${pkgdir//\//.}" ]] || die "package line ('$pkg') must stay ${pkgdir//\//.}: proof-new placed the file by it"
  local dest="$TREE/$module/src/test/java/$pkgdir/$cls.java"
  local report="$TREE/$module/target/surefire-reports/$pkg.$cls.txt"
  local log="$STATE_DIR/proofs/$cls.log" rc=0
  rm -f "$report"   # a report left by an earlier run of this proof must not be read as this run's result
  cp "$file" "$dest"
  info "proving $pkg.$cls in module $module (sandbox, ./mvnw test)"
  # No -Dsurefire.failIfNoSpecifiedTests=false: a test that doesn't run must fail the build, not pass as GREEN.
  (cd "$TREE" && ./mvnw -B -ntp test -pl "$module" -Dtest="$cls") >"$log" 2>&1 || rc=$?
  rm -f "$dest" "$TREE/$module/target/test-classes/$pkgdir/$cls"*.class
  local summary; summary="$(grep -hE '^Tests run: [0-9]+' "$report" 2>/dev/null | head -1 | sed 's/, Time elapsed.*//' || true)"

  if [[ $rc -eq 0 ]]; then
    if [[ "$summary" =~ ^Tests\ run:\ [1-9].*Failures:\ 0,\ Errors:\ 0,\ Skipped:\ 0 ]]; then
      mv "$file" "$STATE_DIR/proofs/"
      echo "PROOF_GREEN $pkg.$cls ($summary)"
      return 0
    fi
    echo "PROOF_ERROR $pkg.$cls: build passed but the test did not run cleanly (${summary:-no surefire report}): skipped or disabled?"
    return 1
  fi
  if grep -q 'COMPILATION ERROR' "$log"; then
    grep -E '^\[ERROR\] .*\.java' "$log" | sort -u | head -20
    echo "PROOF_ERROR $pkg.$cls: compilation failed (above). Fix the proof and prove again, or drop it."
    return 1
  fi
  if [[ "$summary" =~ (Failures:\ [1-9]|Errors:\ [1-9]) ]]; then
    # Assertion messages and the first frames of each stack trace: enough to see what failed and where.
    awk '/^[ \t]+at /{ if (++frames <= 4) print; next } { frames=0; print }' "$report" | head -60
    mv "$file" "$STATE_DIR/proofs/"
    echo "PROOF_RED $pkg.$cls ($summary)"
    return 0
  fi
  tail -30 "$log"
  echo "PROOF_ERROR $pkg.$cls: build failed before the test ran (log: $log)"
  return 1
}

cmd_drop() {
  [[ $# -eq 1 ]] || die "usage: drop <proof file>"
  proof_file_check "$1"; rm -f "$1"; echo "DROP_OK $1"
}

cmd_cleanup() {
  [[ -d "$STATE_DIR" ]] || { echo "CLEANUP_OK nothing-to-clean"; return 0; }
  local verdict="repo-unchanged"
  if [[ -f "$STATE_DIR/status.before" ]] && ! diff -q "$STATE_DIR/status.before" <(status_snapshot) >/dev/null; then
    echo "WARN: git status differs from when the review started (the review must not modify the repo):"
    diff "$STATE_DIR/status.before" <(status_snapshot) || true
    verdict="repo-changed"
  fi
  rm -rf "$STATE_DIR"
  echo "CLEANUP_OK $verdict"
}

case "${1:-}" in
  scope)     shift; cmd_scope "$@" ;;
  tree)      cmd_tree ;;
  proof-new) shift; cmd_proof_new "$@" ;;
  prove)     shift; cmd_prove "$@" ;;
  drop)      shift; cmd_drop "$@" ;;
  cleanup)   cmd_cleanup ;;
  *) sed -n '2,/^$/p' "$0"; exit 1 ;;
esac
