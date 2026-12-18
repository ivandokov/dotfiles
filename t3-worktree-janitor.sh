#!/bin/bash
#
# Free disk space taken by T3 Code worktrees in ~/.t3/worktrees/<project>/<worktree>.
#
# A worktree is idle since the last change to a file outside node_modules, or to
# its HEAD, index or reflog in the parent repository. After NM_DAYS idle its
# node_modules directories are deleted, and `pnpm install` brings them back.
# After REMOVE_DAYS idle the worktree is deleted and pruned from its parent
# repository. Its branch stays in the parent, and uncommitted changes are saved
# to ~/.t3/worktree-archive first. A worktree whose parent repository is gone is
# deleted as is.
#
# Runs daily from the com.ivan.t3-worktree-janitor LaunchAgent. Pass --dry-run
# to print what it would do without changing anything.

set -u

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

ROOT="$HOME/.t3/worktrees"
ARCHIVE="$HOME/.t3/worktree-archive"
NM_DAYS=3
REMOVE_DAYS=14

DRY_RUN=0
[ "${1:-}" = "--dry-run" ] && DRY_RUN=1

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

free_space() { df -h "$HOME" | awk 'NR == 2 { print $4 }'; }

gitdir_of() { sed -n 's/^gitdir: //p' "$1/.git" 2>/dev/null; }

# Succeeds when nothing in worktree $1 changed in the last $2 days. Only files
# count: deleting node_modules touches its parent directory.
idle_for() {
    local wt=$1 minutes=$(($2 * 1440)) gitdir
    if [ -n "$(find "$wt" \( -name node_modules -o -name .git \) -prune -o -type f -mmin -"$minutes" -print -quit 2>/dev/null)" ]; then
        return 1
    fi
    gitdir=$(gitdir_of "$wt")
    if [ -n "$gitdir" ] && [ -d "$gitdir" ] &&
        [ -n "$(find "$gitdir/HEAD" "$gitdir/index" "$gitdir/logs" -type f -mmin -"$minutes" -print -quit 2>/dev/null)" ]; then
        return 1
    fi
    return 0
}

# Saves the uncommitted changes of worktree $1 to directory $2, if it has any.
archive_changes() {
    local wt=$1 dest=$2
    [ -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ] && return 0
    mkdir -p "$dest" || return 1
    git -C "$wt" rev-parse HEAD >"$dest/HEAD" || return 1
    git -C "$wt" branch --show-current >>"$dest/HEAD"
    git -C "$wt" diff HEAD --binary >"$dest/changes.patch" || return 1
    git -C "$wt" ls-files --others --exclude-standard -z |
        (cd "$wt" && tar --null -T - -czf "$dest/untracked.tgz") || return 1
    log "saved uncommitted changes of $wt to $dest"
}

remove_worktree() {
    local wt=$1 gitdir common=""
    gitdir=$(gitdir_of "$wt")
    if [ -n "$gitdir" ] && [ -d "$gitdir" ]; then
        common=$(cd "$gitdir/../.." && pwd)
        if [ "$DRY_RUN" = 1 ]; then
            [ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ] && log "would save uncommitted changes of $wt"
        else
            local project
            project=$(basename "$(dirname "$wt")")
            if ! archive_changes "$wt" "$ARCHIVE/$project/$(basename "$wt")-$(date +%Y%m%d)"; then
                log "skipped $wt: could not save its uncommitted changes"
                return
            fi
        fi
    fi
    if [ "$DRY_RUN" = 1 ]; then
        log "would remove $wt ($(du -sh "$wt" 2>/dev/null | cut -f1))"
        return
    fi
    log "removing $wt ($(du -sh "$wt" 2>/dev/null | cut -f1))"
    rm -rf "$wt"
    [ -n "$common" ] && git --git-dir="$common" worktree prune
}

drop_node_modules() {
    local wt=$1 dirs
    dirs=$(find "$wt" -name node_modules -type d -prune 2>/dev/null)
    [ -z "$dirs" ] && return
    if [ "$DRY_RUN" = 1 ]; then
        log "would delete node_modules in $wt ($(echo "$dirs" | tr '\n' '\0' | xargs -0 du -sch 2>/dev/null | tail -1 | cut -f1))"
        return
    fi
    log "deleting node_modules in $wt"
    find "$wt" -name node_modules -type d -prune -exec rm -rf {} +
}

[ -d "$ROOT" ] || exit 0
log "start, $(free_space) free"
for wt in "$ROOT"/*/*/; do
    [ -d "$wt" ] || continue
    wt=${wt%/}
    if idle_for "$wt" "$REMOVE_DAYS"; then
        remove_worktree "$wt"
    elif idle_for "$wt" "$NM_DAYS"; then
        drop_node_modules "$wt"
    fi
done
log "done, $(free_space) free"
