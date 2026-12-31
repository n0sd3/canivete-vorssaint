# Canivete

Fork pessoal do [Vorssaint](https://github.com/vorssaint/vorssaint-utils), um app de barra de menus para macOS.

**[Ler o README original do Vorssaint](../README.md)** para conhecer tudo o que o app já faz. Esta página mostra só o que o Canivete tem de diferente.

## O que o Canivete acrescenta

### Captura de tela
- Aplica o fundo no momento da captura, sem abrir o editor.
- O fundo (predefinição, cor, degradê ou imagem, margem, cantos e desfoque) é escolhido nos Ajustes.

### Ditado
- Dita em qualquer app, segurando um atalho ou tocando para começar e parar.
- Transcreve no próprio Mac com o SpeechAnalyzer da Apple (macOS 26 ou mais novo).

### Monitor
- Resolução, modos HiDPI ocultos, rotação, organização das telas e telas virtuais.
- Entrada DDC, perfil de cor, HDR, ajustes de imagem e predefinições.
- Night Shift e True Tone.
- Tela totalmente preta com um toque abaixo do brilho mínimo; aumentar o brilho ou Esc restaura.
- Volume pelo teclado também em um monitor que não informa número de série, quando ele é o único externo.

### Mouse Delux M900 PRO 8K
- Bateria na barra de menus, com aviso de carga baixa.
- DPI e cores, polling, opções do sensor, luz, repouso e debounce.
- Função de cada botão, macros gravadas no mouse e botões que rodam scripts.
- Vários perfis, pelo receptor 2.4G ou pelo cabo.
- O mouse não informa o que está gravado nele: nada é enviado até você clicar em **Enviar perfil ao mouse**.
- Só o modelo de código `0x30`. Projeto sem vínculo com a Delux; use por sua conta e risco.

## Identidade

- Instala como **Canivete** (`io.github.n0sd3.canivete`), ao lado do Vorssaint oficial, com ícone próprio.
- O atualizador do app só abre a página da versão nova do projeto original.

## Compilar e instalar

```sh
./build.sh --install
```

## Atualizar a partir do original

```sh
./Tools/fork-update.sh          # mostra o que mudou
./Tools/fork-update.sh --apply  # reaplica o fork sobre a versão nova
./build.sh --test
./build.sh --install
```

## Créditos e licença

- Base: [Vorssaint](https://github.com/vorssaint/vorssaint-utils), GPL-3.0. O Canivete segue a mesma [licença](../LICENSE).
- Controles de monitor inspirados no [Crisp](https://github.com/didriksg/Crisp).
- Ditado inspirado no [Handy](https://github.com/cjpais/Handy).
- Mouse portado do [delux-mouse](https://github.com/n0sd3/delux-mouse) (MIT).
