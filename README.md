# AppLeitura

Prova de conceito de leitura de EPUB sem DRM em SwiftUI para iPhone e iPad (iOS 17+).

## Executar

1. Abra `AppLeitura.xcodeproj` no Xcode 27.2 ou compatível com o formato `project.xcproj`.
2. Aguarde o Swift Package Manager resolver o [Readium Swift Toolkit 3.11.1](https://github.com/readium/swift-toolkit/tree/3.11.1). O projeto também resolve Google Mobile Ads e User Messaging Platform via Swift Package Manager.
3. Selecione um simulador de iPhone ou iPad e pressione ⌘R.
4. Entre com a Apple ou escolha **Continuar sem conta**. Com a biblioteca vazia, toque em **Abrir livro de exemplo**. Para arquivos próprios, use **Importar EPUB** e selecione um ou mais livros no Arquivos.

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

- Pesquise título ou autor e alterne entre recentes e ordem alfabética. Mantenha uma capa ou linha pressionada para mudar o estado. **Continuar lendo** mostra todos os livros em leitura, do mais recente para o mais antigo.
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

O Locator representa o início da tela. O app verifica se o último recurso da ordem de leitura está visível até o fim. Nesse caso mostra 100% e persiste o indicador separadamente, mantendo o Locator para reabrir a página. Voltar uma página recalcula o progresso. Abra o exemplo, avance até o terceiro capítulo, feche, reabra e volte ao primeiro. Ao chegar ao fim, o livro em leitura passa para Lidos. A ação manual de concluir também exibe 100% na biblioteca e preserva a posição do leitor. Para atualizar o percentual de um livro antigo, reabra a última página.

## Entrada com a Apple

O app usa o botão nativo de AuthenticationServices. O modo **Continuar sem conta** mantém a leitura local e permite entrar depois em **Ajustes → Conta**. O app guarda no Keychain apenas o identificador opaco retornado pela Apple. Ao reabrir, verifica a autorização antes de conectar o CloudKit. Uma falha de rede mantém a biblioteca local acessível. Sair encerra a sessão do app e limpa o identificador e o catálogo remoto em memória. Os livros locais continuam disponíveis para quem usa este aparelho.

A sessão do app e o iCloud do sistema são independentes. O banco privado do CloudKit pertence à conta iCloud configurada no dispositivo. O login não troca essa conta. A sincronização automática fica ativa por padrão ao entrar e pode ser desligada em Ajustes. Sem uma sessão válida, o app mantém apenas a biblioteca local.

### Configuração para aparelho físico

- O perfil de desenvolvimento deve incluir **Sign in with Apple** e **iCloud → CloudKit** para o App ID do app e um contêiner associado. Preserve o Bundle ID de instalações existentes para manter o acesso aos dados.
- O target AppLeitura usa `iCloud.readingApp` no simulador e em aparelhos físicos. Mantenha o valor de `LEITURA_CLOUD_CONTAINER` igual ao contêiner autorizado em `AppLeitura/AppLeitura.entitlements`. O app lê esse valor na chave `CloudContainer` do Info.plist compilado.
- Para testar em dois dispositivos, instale a mesma versão nos dois e use a mesma conta do iCloud e o mesmo ambiente CloudKit. A importação salva uma cópia local antes do envio ao iCloud.
- Teste a entrada, o cancelamento, a reabertura sem rede e a saída. Com uma conta iCloud de teste, confira o estado em **Ajustes** e sincronize um EPUB. Valide também a revogação da autorização e a mudança de conta iCloud.

## Sincronização automática com CloudKit

O app usa a zona privada `LeituraZone` do contêiner configurado, listando alterações com `recordZoneChanges` (sem depender de índice **Queryable** em `recordName`). O tipo `LeituraBook` mantém os campos `title` (String), `state` e `epub` (Asset). Publique o esquema no CloudKit Console antes de testar em Production e não misture instalações de desenvolvimento com TestFlight no mesmo teste.

- Em **Ajustes → iCloud**, confira a conexão, o controle de sincronização automática, a última sincronização e eventuais erros. **Sincronizar agora** verifica os dois sentidos. Os comandos individuais permanecem disponíveis.
- Ao entrar ou voltar ao primeiro plano, o app compara o catálogo e a biblioteca. Enquanto está ativo, verifica mudanças locais a cada 3 segundos e consulta o catálogo remoto aproximadamente a cada 45 segundos. Ao sair, tenta concluir gravações no tempo concedido pelo iOS. A entrega não é instantânea com o app suspenso ou encerrado.
- Os arquivos e dados em SwiftData continuam disponíveis offline. Após falha, o app tenta novamente com intervalos crescentes. Ao reiniciar, uma nova comparação recupera alterações pendentes. Uma troca de conta do iCloud pausa o compartilhamento automático até reativação explícita.
- O SHA-256 identifica o EPUB, mesmo se for renomeado. O envio inicial inclui o arquivo. Em novas leituras o app compara os dados e baixa apenas o estado de livros existentes. O catálogo usa os identificadores de versão do CloudKit. O app verifica o hash de cada EPUB recebido antes de importá-lo.
- A posição e o estado de leitura usam a alteração mais recente segundo o relógio dos aparelhos. Uma marcação removida continua excluída depois de sincronizar. As sessões usam UUID e mantêm a duração maior de cada sessão. Se o livro estiver aberto, as mudanças locais podem ser enviadas enquanto as externas aguardam o fechamento, preservando a página visível.
- A exclusão local impede o download automático da mesma edição neste aparelho. Para restaurá-la, use **Disponíveis no iCloud**. A exclusão no iCloud preserva as cópias locais. Aparelhos que já sincronizaram a edição não a reenviam automaticamente se o registro remoto tiver sido apagado. Para republicá-la, toque no livro em **Sincronizar livro deste aparelho**.

### Verificação entre dois aparelhos

1. Instale a atualização sobre a versão anterior nos dois dispositivos. Entre com a Apple e verifique a mesma conta do iCloud, o mesmo ambiente e a sincronização ativa.
2. Importe um EPUB no iPad. Abra a biblioteca no iPhone e aguarde um ciclo de atualização. Confira se há uma única cópia e abra o livro.
3. Sem rede, mude de capítulo no iPhone, crie uma nota e um marcador e feche o livro. Reinicie o app e confira os dados offline. Edite outra nota no iPad.
4. Reconecte os dois aparelhos, deixe o app ativo e confira posição, notas e histórico. Exclua uma marcação, volte a sincronizar e confira se ela permanece excluída. Repita a sincronização e confira se as sessões continuam sem duplicação.

Os testes em `AutomaticSyncTests` usam duas bibliotecas isoladas e um serviço em memória para reproduzir falhas, conflitos e trocas de conta. A configuração do serviço real requer validação em aparelhos.

## Biblioteca, perfil e conquistas

- A aba Biblioteca alterna entre grade e lista pelo menu de ordenação. A busca combina título ou autor com os filtros **Todos**, **Lendo**, **Lidos**, **Não lidos** e **Quero ler**. Importações novas começam como não lidas. A abertura automática de um único livro muda o estado para Lendo. Livros já classificados preservam o estado anterior. O ícone de livro substitui uma capa ausente.
- Em Perfil, edite seu nome de exibição e a meta diária. O login não solicita e-mail ou nome à Apple. O perfil privado usa o registro `LeituraProfile` com o campo `profile` (Bytes) na zona padrão do banco privado. Nome e meta têm uma data de atualização separada da associação ao clube. A meta local anterior é preservada.
- Os gráficos e totais são derivados das sessões sincronizadas em `LeituraZone`, dos livros locais e das marcações. Um livro excluído apenas do aparelho deixa de contribuir para os totais desse aparelho. Um dia ativo exige um minuto de leitura acumulado. A sequência inclui ontem enquanto a meta mínima de hoje ainda não foi atingida. As conquistas refletem os dados disponíveis na biblioteca.

## Clube do livro e ranking semanal

O perfil permite vários clubes. A aba Clubes reúne os grupos da conta atual e preserva o vínculo anterior. Entradas, saídas, metas, apelidos e pontuações são independentes. O mesmo EPUB pode valer para vários grupos, respeitando a data de entrada em cada um.

1. Em **Clubes → Criar**, escolha uma obra da biblioteca. Confira título e autoria antes de publicar. O convite CLUBE- contém somente um identificador, sem chave de arquivo.
2. Em **Clubes → Entrar**, cole o convite e toque em **Ver livro sugerido**. O app sugere uma cópia local se o título coincidir com um único livro. Confira a edição antes de confirmar. Se necessário, importe sua própria cópia na Biblioteca. A correspondência entre edições depende da confirmação do leitor.
3. O clube publica nome, título, autor quando disponível, meta, apelidos e pontuações. Nenhuma capa, arquivo ou hash do livro é enviado ao clube. O hash da cópia escolhida permanece no perfil privado para localizar a mesma edição nos dispositivos do leitor. A biblioteca privada continua a usar iCloud conforme os ajustes.
4. Apenas os minutos da cópia vinculada após a entrada contam. A semana começa às 00h UTC de segunda-feira. A leitura offline é recalculada ao reconectar na mesma semana. O ranking é atualizado ao abrir o grupo e a cada 45 segundos com a tela ativa.
5. Convites LEITURA- anteriores permitem consultar apenas os metadados nesta versão. Não encaminhe esses convites antigos. Gere o convite CLUBE- pelo app atualizado. Arquivos já enviados ao campo encryptedEPUB continuam no servidor até remoção pelo responsável. Clientes antigos ainda podem acessá-los. Revise os registros antigos antes da distribuição.

- No CloudKit Console, configure os tipos no banco público do mesmo contêiner. Para `LeituraClub`, use `name`, `book` e **`author` (String)** e `goal` (Int64). O campo author é opcional para registros antigos. Para `LeituraScore`, use `clubID` e `alias` (String), `minutes` (Int64) e `week` (Date/Time). Adicione um índice **Queryable** em `LeituraScore.clubID`. Permita leitura e criação para usuários autenticados. Restrinja escrita e exclusão ao criador de cada registro. Confira o esquema de Development antes de publicar em Production.
- Teste com **duas contas iCloud diferentes** criando e entrando no mesmo clube. Leia a cópia local vinculada por mais de um minuto em cada conta. Confira a atualização automática. Leia outro título e verifique que o placar não mudou. Teste também leitura offline, reconexão, empate e saída. Para validar o perfil e a biblioteca entre aparelhos, use a **mesma conta**.
- Antes da distribuição, revise moderação, denúncia e bloqueio de conteúdo público, exclusão de clubes e validação das pontuações no servidor. Esta versão calcula os minutos no cliente e não oferece proteção contra fraude competitiva.

## Assinaturas e publicidade

- Selecione o esquema **LeituraLocal** para simular compras com `AppLeituraTests/Leitura.storekit`. Os valores são exemplos locais. A assinatura libera a análise de 7 e 30 dias no histórico e remove o banner. Os recursos de leitura e o iCloud permanecem disponíveis no plano gratuito.
- Para a loja, configure no mesmo grupo as assinaturas renováveis `leitura.plus.monthly` e `leitura.plus.yearly`. Cadastre preços e traduções, defina `LEITURA_PRIVACY_URL` com a política pública HTTPS e valide compras, cancelamento, expiração e restauração em Sandbox usando o esquema **AppLeitura**.
- Os valores `ADMOB_APP_ID` e `ADMOB_BANNER_ID` de fábrica são de teste. O banner de teste fica desativado em Release. Antes de distribuir, configure IDs próprios, mensagens de privacidade no AdMob e valide a UMP nas regiões atendidas. A biblioteca solicita anúncios não personalizados somente depois da consulta à assinatura e autorização da UMP. Não há anúncios no leitor. Falhas não bloqueiam o acesso aos livros.
- Confira os manifestos dos SDKs e o relatório de privacidade do arquivo final. O manifesto do app declara o uso de UserDefaults para preferências internas.

## Foto de perfil e animação

Toque na câmera em Perfil para escolher, substituir ou remover a foto. A miniatura JPEG quadrada (até 640 px) é salva no perfil privado já existente. A data da alteração é independente do nome, meta e clubes. Não é preciso adicionar um campo no CloudKit. Teste com a mesma conta em dois aparelhos, inclusive removendo a foto offline e reconectando. O indicador com o livro aparece durante a conexão e a sincronização. Com Reduzir Movimento ativado, ele fica estático.

## Documentos para GitHub Pages

A pasta `docs` é autônoma. Revise a identidade do responsável, contato, textos legais e práticas da versão distribuída. Para o repositório Dequiz/AppLeitura, publique pelo GitHub em Settings → Pages → Deploy from a branch, escolhendo a branch com os documentos e a pasta /docs. Não torne público o código do aplicativo para publicar os documentos. Se usar outro repositório ou domínio, atualize as configurações LEITURA_PRIVACY_URL e LEITURA_TERMS_URL do target antes de distribuir o app.

- https://dequiz.github.io/AppLeitura/privacidade.html
- https://dequiz.github.io/AppLeitura/termos.html

Depois da publicação, teste as páginas sem autenticação, confira os links em Ajustes e informe o endereço público da política no App Store Connect.
