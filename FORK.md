# Fork pessoal do Vorssaint

Base: [vorssaint/vorssaint-utils](https://github.com/vorssaint/vorssaint-utils), GPL-3.0.

## Melhorias
- **Aplicar o fundo ao capturar** (Ajustes > Captura de tela).
- **Ditado** com o SpeechAnalyzer da Apple (Ajustes > Ditado, no grupo Som, macOS 26+).
- **Tela preta** com um toque abaixo do brilho mínimo; aumentar ou Esc restaura.
- **Controles de monitor** (Ajustes, junto do brilho): resolução, rotação,
  organização, entrada DDC, perfil de cor, predefinições, telas virtuais,
  Night Shift e True Tone.
- **Mouse Delux M900 PRO 8K** (Ajustes > Mouse Delux): bateria na barra de menus,
  DPI, botões, scripts, macros, luz e perfis. A bateria fica junto do ícone
  do app ou em um ícone separado, à sua escolha.

- **Teclado externo** (Ajustes > Teclado externo): troca a entrada ao conectar e volta ao desconectar.

## Receber atualizações
No GitHub do projeto original, use *Watch > Custom > Releases* para ser avisado.

```sh
./Tools/fork-update.sh          # analisa a versão nova
./Tools/fork-update.sh --apply  # reaplica as melhorias sobre ela
./build.sh --test
./build.sh --install
```

Se o `git push` recusar arquivos de `.github/workflows`, rode antes
`gh auth refresh -s workflow`.

## Identidade

O fork se instala como **Canivete** (`io.github.n0sd3.canivete`), ao lado do
Vorssaint oficial, sem tocar nele. Ícone próprio em `Tools/MakeForkIcon.swift`.
O atualizador do app só abre a página da versão nova; quem a traz para cá é
`Tools/fork-update.sh`. O nome é definido em `build.sh` e `AppInfo.swift`.
