# Instrução para agentes de código

Todo agente de código que for trabalhar neste projeto deve apenas reaplicar as alterações exclusivas deste repositório sobre as atualizações do mainstream.

- Mainstream: [vorssaint/vorssaint-utils](https://github.com/vorssaint/vorssaint-utils).
- Alterações exclusivas: os commits deste repositório que não existem no mainstream (descritas em [FORK.md](FORK.md)).
- Como fazer: `./Tools/fork-update.sh` mostra o que mudou e `./Tools/fork-update.sh --apply` reaplica as alterações exclusivas. Depois, `./build.sh --test`.
