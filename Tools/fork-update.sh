#!/bin/bash
# Fork: analisa a versão nova do projeto original e reaplica as melhorias.
#   ./Tools/fork-update.sh           mostra o que mudou (não altera nada)
#   ./Tools/fork-update.sh --apply   reaplica os commits do fork sobre ela
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

git remote get-url upstream >/dev/null 2>&1 \
    || git remote add upstream https://github.com/vorssaint/vorssaint-utils.git
git fetch --quiet --tags upstream

current=$(git describe --tags --match 'v*' --abbrev=0)
latest=$(git tag -l 'v*' --sort=-v:refname | grep -E '^v[0-9]+(\.[0-9]+)+$' | head -1)
if [[ "$current" == "$latest" ]]; then
    echo "Já está na última versão: $current"
    exit 0
fi

echo "Versão nova: $current -> $latest"
if [[ "${1:-}" != "--apply" ]]; then
    echo
    echo "== Novidades (CHANGELOG)"
    git diff "$current" "$latest" -- CHANGELOG.md | sed -n 's/^+//p' | sed 1d
    echo "== Arquivos que o fork e a versão nova alteraram (chance de conflito)"
    comm -12 <(git diff --name-only "$current" HEAD | sort) \
             <(git diff --name-only "$current" "$latest" | sort)
    echo
    echo "Para reaplicar: ./Tools/fork-update.sh --apply"
    exit 0
fi

if [[ -n "$(git status --porcelain)" ]]; then
    echo "Há mudanças sem commit; faça o commit antes." >&2
    exit 1
fi
backup="backup/antes-de-$latest-$(date +%Y%m%d-%H%M%S)"
git branch "$backup"
echo "Cópia de segurança: $backup"
git rebase --onto "$latest" "$(git merge-base HEAD "$latest")" || {
    echo "Conflito: resolva, rode 'git rebase --continue' (ou 'git rebase --abort')." >&2
    exit 1
}
echo "Pronto. Agora: ./build.sh --test && ./build.sh --install"
echo "Depois:        git push --force-with-lease origin HEAD"
