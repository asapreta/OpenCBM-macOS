# OpenCBM para macOS

[English](README.md) · [Português (Brasil)](README.pt-BR.md)

Interface nativa em SwiftUI para os adaptadores USB XUM1541 (incluindo ZoomFloppy) e XU1541. O aplicativo exige macOS 13 ou posterior. Oferece os temas Light, Dark e 1541 Classic, além da opção de acompanhar a aparência do sistema. A ilustração do drive 1541 usa LEDs virtuais para indicar detecção, atividade e erros.

[Baixar OpenCBM v0.2.11 (Universal 2)](https://github.com/asapreta/OpenCBM-macOS/releases/tag/v0.2.11)

## Capturas de tela

![Formatação de um disquete em um Commodore 1541-II, com o mosaico e a barra de progresso visíveis no tema 1541 Classic · Right Keys.](docs/screenshots/formatting-1541-ii.webp)

| Dark | 1541 Classic · Center Keys |
| --- | --- |
| <img src="docs/screenshots/dark.webp" alt="OpenCBM no tema Dark" width="390"> | <img src="docs/screenshots/classic-center-keys.webp" alt="OpenCBM com as teclas do tema Classic entre os painéis de arquivos" width="390"> |

## Instalação e uso

Baixe o ZIP Universal 2 na página da release, extraia o arquivo e abra `OpenCBM.app` pelo Finder. O pacote inclui os executáveis nativos do OpenCBM, os plugins USB e a libusb. O aplicativo cria a configuração do adaptador em uma pasta temporária privada para cada operação. O uso pelo Finder dispensa Homebrew e Terminal. A build tem assinatura ad hoc e a notarização está pendente.

Para testar uma build de desenvolvimento, baixe o artefato `OpenCBM-Universal-2` no [GitHub Actions](https://github.com/asapreta/OpenCBM-macOS/actions) e extraia também o arquivo `OpenCBM.zip` que vem dentro dele.

Selecione o adaptador USB, clique em **Detect** e escolha um drive. **Directory** mostra o conteúdo do disquete. O menu **Tools** inclui identificação do drive, consulta de status e reset do barramento IEC.

**Read disk** copia um disquete padrão de 35 trilhas para uma imagem D64 no Mac. A imagem só é salva depois que os 683 blocos são copiados. **Write disk** grava um D64 padrão de 35 trilhas no disquete selecionado, após confirmação explícita. Use um disquete formatado e gravável. As transferências requerem um drive detectado compatível com 1541, 1570 ou 1571, no endereço IEC de 8 a 11. Se a gravação for cancelada ou falhar, o disquete pode ficar parcialmente sobrescrito.

Selecione os arquivos no painel **Mac files** ou arraste-os para **Commodore directory**. Ao selecionar um único D64, **Write D64…** abre a confirmação de sobrescrita. Ao selecionar arquivos soltos, escolha **Save as D64…** para salvar uma imagem no Mac ou **Copy to drive** para copiar os arquivos diretamente para o disquete. A cópia usa o tipo PRG, SEQ ou USR escolhido e preserva os bytes dos arquivos. Se um nome já existir no disquete, o drive informa o conflito e preserva o arquivo existente.

No painel do Commodore, use as caixas de seleção e **Select all files** para marcar os arquivos que podem ser lidos. **Copy to Mac…** ou arrastar para **Mac files** copia a seleção para a pasta exibida no Mac. Quando todos os arquivos estão marcados, o aplicativo também oferece **Save whole disk as D64…**. Em caso de conflito no Mac, os arquivos novos recebem um sufixo numérico.

**Tools → Format disk…** formata e verifica um disquete de 35 trilhas após a confirmação de apagamento. Use **Up** no painel **Mac files** para subir uma pasta. A barra de progresso acompanha o percentual informado pelo motor nas operações com imagens, as trilhas na formatação e os arquivos concluídos na cópia.

É possível salvar um D64 mesmo sem drive conectado. Use **Tools → Review file types…** para alterar o tipo de um arquivo ou adicionar arquivos de outras pastas. Os nomes no Commodore têm até 16 caracteres. Se dois nomes coincidirem após a normalização, o aplicativo acrescenta sufixos para distingui-los. Uma imagem padrão comporta até 144 entradas de diretório e 664 blocos de dados.

## Compilação a partir do código-fonte

No macOS, com as ferramentas de linha de comando do Xcode instaladas, execute `bash Scripts/build.sh` para compilar a interface Universal 2. No desenvolvimento local, ela pode usar uma instalação existente do OpenCBM. O fluxo do GitHub Actions usa o Homebrew para instalar duas ferramentas de compilação, compila o motor integrado em ambientes nativos Intel e Apple Silicon, reúne os binários das duas arquiteturas e verifica o pacote depois de movê-lo para um caminho com espaços. Os testes cobrem detecção de drives, saída de subprocessos, limite de tempo, cancelamento, confirmação de transferências completas, estrutura de imagens D64, conteúdo dos arquivos, alocação de blocos e mapas de erros.

OpenCBM e libusb são componentes de projetos independentes. Os arquivos-fonte exatos e suas licenças estão dentro do aplicativo, em `Contents/Resources/EngineSource`. Os comandos de compilação e empacotamento estão em [Scripts/build-engine.sh](Scripts/build-engine.sh) e [Scripts/build.sh](Scripts/build.sh).

- [Projeto OpenCBM](https://github.com/OpenCBM/OpenCBM)
- [Projeto libusb](https://github.com/libusb/libusb)

**Tools → Clean drive head…** executa um ciclo curto de limpeza com um disquete de limpeza inserido em uma 1541 com ROM compatível. A rotina verifica o controlador, move a cabeça por uma curta distância, retorna à posição inicial e desliga o motor automaticamente. Durante o ciclo, o drive roda com a gravação desativada e sem leitura de setores. A rotina foi testada em um simulador 6502.
