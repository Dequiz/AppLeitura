# AppLeitura

Prova de conceito de leitura de EPUB sem DRM em SwiftUI para iPhone e iPad (iOS 17+).

## Executar

1. Abra `AppLeitura.xcodeproj` no Xcode 27.2 ou compatível com o formato `project.xcproj`.
2. Aguarde o Swift Package Manager resolver o [Readium Swift Toolkit 3.11.1](https://github.com/readium/swift-toolkit/tree/3.11.1). O projeto também resolve Google Mobile Ads e User Messaging Platform via Swift Package Manager.
3. Selecione um simulador de iPhone ou iPad e pressione ⌘R.
4. Com a biblioteca vazia, toque em **Abrir livro de exemplo**. Para arquivos próprios, use **Importar EPUB** e selecione um ou mais livros no Arquivos.

## Como o EPUB chega à tela

- `ContentView.swift` recebe a URL pelo seletor de arquivos do sistema.
- `BookFiles` copia o livro para Application Support/Books com um UUID. O acesso temporário ao arquivo original termina ao concluir a cópia. O SHA-256 é calculado em blocos de 1 MiB durante a transferência.
- `EPUBReader.importBook` compara o hash com os da biblioteca. Na primeira comparação, os arquivos antigos que não têm hash são lidos localmente. Dois EPUBs com bytes idênticos compartilham o registro existente, mesmo com nomes diferentes. Edições diferentes podem ter o mesmo nome.
- `AssetRetriever` (ReadiumShared) identifica o arquivo. `PublicationOpener` (ReadiumStreamer) interpreta a publicação e fornece os metadados.
- A seleção de um novo livro abre o leitor automaticamente. Em lote, cada EPUB válido é salvo individualmente, sem criar navegadores. Cancelar interrompe o restante da fila e mantém o que já foi salvo. O relatório permite abrir duplicatas existentes e identifica arquivos rejeitados.
- `EPUBReader.makeReading` cria o `EPUBNavigatorViewController` somente para leitura. `EPUBView` integra esse controlador UIKit ao SwiftUI com UIViewControllerRepresentable.
- O delegate salva o Locator em JSON por livro. Na próxima abertura ele é passado como initialLocation. O menu de aparência usa submitPreferences para alterar tema e escala da fonte.

## Capas e autores

Ao abrir o livro, `EPUBReader` lê o título e os autores da publicação. Registros antigos com apenas UUID e título continuam válidos e recebem os metadados na próxima abertura. Se o índice não puder ser decodificado, a biblioteca bloqueia novas importações para evitar sobrescrever os registros.

`CoverCache` usa o Readium para gerar um JPEG de até 300 × 450 pixels em `Caches/Covers/<UUID>.jpg`. A gravação é atômica. Uma miniatura ausente ou inválida é recriada ao reabrir o livro, se houver capa. `BookRow` carrega somente a miniatura e mostra um ícone quando ela não está disponível.

## Teste manual

- Deslize da direita para a esquerda até o capítulo “A janela azul”. Mude o tema e aumente a fonte. Feche, encerre o app e reabra o livro. Confira capítulo e aparência.
- Importe outro EPUB. Alterne entre os dois livros e confira se cada um mantém sua posição. A aparência é global.
- Compare o exemplo sem capa com um EPUB ilustrado. Confira título, autores e miniatura ao fechar o leitor e após reiniciar o app. Toque na linha para reabrir o livro.
- Cancele o seletor e tente importar um arquivo inválido com extensão .epub. A biblioteca deve permanecer intacta.
- Renomeie uma cópia de um livro já lido. Ao importá-la, toque em **Abrir** no relatório e confira o progresso salvo e a ausência de uma segunda linha.
- Em duas pastas, dê o mesmo nome a EPUBs diferentes. Importe ambos e confira que os dois ficaram disponíveis. Em outro lote, misture um arquivo novo, uma duplicata e um inválido. Confira o relatório e os livros salvos.

## Armazenamento e recuperação

O repositório `LibraryStore` recebe um contêiner SwiftData. O esquema local `LibraryV2` guarda livros, posição, marcações, sessões e o registro de migração. O EPUB permanece em `Application Support/Books/<UUID>.epub`. As preferências globais de leitura e a meta diária continuam em UserDefaults.

Na primeira abertura, o app lê os dados de `library` e cada `position.<UUID>`, valida os localizadores e grava os livros. Um segundo contexto confere contagem, IDs, metadados e posições antes de registrar a conclusão. Se a execução parar entre as gravações, a conferência é repetida. Em caso de inconsistência, a abertura é bloqueada para impedir a substituição do índice. Preserve o contêiner do app para diagnóstico. A origem em UserDefaults permanece intacta, mas não recebe novas leituras nem contém cópias dos EPUBs.

## Uso e verificação manual

- Pesquise título ou autor e alterne entre recentes e ordem alfabética. Mantenha a linha pressionada para mudar o estado. **Continuar lendo** mostra o livro em leitura aberto mais recentemente.
- Deslize uma linha para excluir. Cancele e confira o progresso. Com um livro de teste, confirme e verifique se o original externo permanece disponível. Se a limpeza falhar, use **Concluir exclusão**. A exclusão remove a cópia interna, a capa, o progresso atual, as marcações e as sessões do livro.
- Abra o sumário e mude de capítulo. Salve um marca-página. Em **Aparência**, ajuste fonte, margens e entrelinhas. Alterne rolagem e rotação, volte ao marca-página por **Marcações** e restaure o padrão. EPUBs de layout fixo têm ajustes de texto desabilitados.
- Toque no marca-texto sem seleção e confira o aviso. Selecione um trecho, toque no marca-texto, escolha a cor e escreva uma nota. Reinicie, confira o destaque, edite a nota e deslize a marcação para apagar. Confira o isolamento entre dois livros.
- Em **Histórico**, ajuste a meta global e filtre as sessões por livro. O relógio salva a cada dez segundos e nas interações, divide sessões à meia-noite e pausa com painéis abertos, em segundo plano ou após dois minutos sem toque ou mudança de posição. Encerramento forçado pode perder os últimos segundos da sessão.

## Testes automatizados

Selecione o esquema compartilhado **Regression** e um simulador iOS no Xcode. Execute ⌘U. Pelo terminal, substitua o UUID pelo de um simulador disponível em `xcrun simctl list devices available`.

```sh
xcodebuild -project AppLeitura.xcodeproj -scheme Regression -configuration Debug \
  -destination 'platform=iOS Simulator,id=UUID' -parallel-testing-enabled NO test
```

Os testes usam bancos isolados e verificam migração, reinício, índices inconsistentes, importação, abertura do exemplo, duplicatas, marcações, exclusão e tempo ativo. Os testes de repositório não simulam gestos na interface.

## Pendências antes do TestFlight

- Configurar identificador definitivo, equipe, assinatura e ícone do app. Gerar e validar um arquivo Release para dispositivo.
- Conferir a atualização sobre uma instalação anterior com uma biblioteca de teste, inclusive pouco espaço em disco. Medir o desempenho com muitos livros e sessões. O repositório ainda mantém os registros em memória.
- Testar em iPhone e iPad físicos, incluindo iOS 17, VoiceOver, tamanhos de texto acessíveis, contraste, rotação, layout fixo e seleção no leitor.
- Revisar declarações de privacidade e manifestos, política de privacidade, metadados e avisos das dependências do arquivo final. Os avisos locais estão em `AppLeitura/Resources/Licencas.txt` e em **Histórico → Licenças de código aberto**.

A comparação de duplicatas usa os bytes do arquivo. EPUBs recompactados podem ser considerados diferentes. O app não desbloqueia DRM.

## Organização

- `AppLeitura/App` inicia o repositório e injeta assinatura, anúncios e iCloud no ambiente SwiftUI.
- `Core/Books` contém Readium, cópia, hash e cache. `Core/Persistence` preserva o esquema V1 e migra para V2 com campos opcionais para sincronização e fim do livro.
- `Core/Cloud`, `Core/Commerce` e `Core/Ads` separam CloudKit, StoreKit 2 e AdMob.
- `Features` reúne Biblioteca (Library), Leitor (Reader), Histórico (History) e Ajustes (Settings). `Resources` agrupa EPUB de exemplo, avisos e manifesto de privacidade.
- `Configuration` contém as configurações de compilação. `AppLeituraTests` contém testes e o catálogo StoreKit simulado.

## Progresso

O Locator representa o início da tela. O app verifica se o último recurso da ordem de leitura está visível até o fim. Nesse caso mostra 100% e persiste o indicador separadamente, mantendo o Locator para reabrir a página. Voltar uma página recalcula o progresso. Abra o exemplo, avance até o terceiro capítulo, feche, reabra e volte ao primeiro. O estado manual “Finalizado” continua independente. Para atualizar o percentual de um livro antigo, reabra a última página.

## Sincronização manual com CloudKit

1. Configure um identificador definitivo e um contêiner privado da equipe no portal Apple e habilite iCloud com CloudKit no target. Use `CODE_SIGN_ENTITLEMENTS = Configuration/Cloud.entitlements` e defina `LEITURA_CLOUD_CONTAINER` com o identificador cadastrado (prefixo `iCloud.`). Mantenha ambos sem valor para compilar somente com armazenamento local.
2. Em desenvolvimento, crie o tipo `LeituraBook` com `title` (String), `state` e `epub` (Asset). Habilite consulta por recordName para listar registros. Valide no ambiente de desenvolvimento antes de publicar o esquema em produção.
3. Em Ajustes, toque no livro local para sincronizar. No segundo aparelho com a mesma conta, use **Buscar livros no iCloud** e toque no livro remoto para baixar. Após editar em qualquer aparelho, toque novamente no livro local para combinar dados. Sem rede, o SwiftData mantém as alterações até a próxima sincronização solicitada.
4. O SHA-256 identifica a edição. O envio inicial inclui o EPUB. Sincronizações seguintes consultam os metadados sem baixar o arquivo do livro. Posição e estado seguem a alteração mais recente pelo relógio de cada aparelho. Notas usam UUID e data de edição, exclusões prevalecem e sessões são unificadas por UUID. Se houver escrita simultânea, repita a operação. A exclusão local não apaga a nuvem. Deslize um livro remoto para excluir sua cópia do iCloud. Uma nova sincronização local poderá reenviá-lo.

## Assinaturas e publicidade

- Selecione o esquema **LeituraLocal** para simular compras com `AppLeituraTests/Leitura.storekit`. Os valores são exemplos locais. A assinatura libera a análise de 7 e 30 dias no histórico e remove o banner. Os recursos de leitura e o iCloud permanecem disponíveis no plano gratuito.
- Para a loja, configure no mesmo grupo as assinaturas renováveis `leitura.plus.monthly` e `leitura.plus.yearly`. Cadastre preços e traduções, defina `LEITURA_PRIVACY_URL` com a política pública HTTPS e valide compras, cancelamento, expiração e restauração em Sandbox usando o esquema **AppLeitura**.
- Os valores `ADMOB_APP_ID` e `ADMOB_BANNER_ID` de fábrica são de teste. O banner de teste fica desativado em Release. Antes de distribuir, configure IDs próprios, mensagens de privacidade no AdMob e valide a UMP nas regiões atendidas. A biblioteca solicita anúncios não personalizados somente depois da consulta à assinatura e autorização da UMP. Não há anúncios no leitor. Falhas não bloqueiam o acesso aos livros.
- Confira os manifestos dos SDKs e o relatório de privacidade do arquivo final. O manifesto do app declara o uso de UserDefaults para preferências internas.
