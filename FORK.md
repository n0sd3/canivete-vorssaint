# Fork pessoal do Vorssaint

Base: [vorssaint/vorssaint-utils](https://github.com/vorssaint/vorssaint-utils), GPL-3.0.

## Melhorias
- **Aplicar o fundo ao capturar** (Ajustes > Captura de tela): copiar, salvar,
  compartilhar, fixar e arrastar saem com o último fundo escolhido no editor.

## Receber atualizações
No GitHub do projeto original, use *Watch > Custom > Releases* para ser avisado.

```sh
./Tools/fork-update.sh          # analisa a versão nova
./Tools/fork-update.sh --apply  # reaplica as melhorias sobre ela
./build.sh --test
./build.sh --dev --install
```

Se o `git push` recusar arquivos de `.github/workflows`, rode antes
`gh auth refresh -s workflow`.

O build `--dev` é um app separado, "Vorssaint (Developer)", com preferências e
permissões próprias. Ele não se atualiza sozinho.
