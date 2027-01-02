# Spirit's Sword (MyBible MP iOS) — reconstrução nativa

Projeto SwiftUI para iOS, compilável remotamente pelo GitHub Actions. Esta versão implementa a primeira fatia funcional da reconstrução: importação de módulos SQLite do MyBible, biblioteca local, leitura por livro/capítulo, pesquisa textual e favoritos persistentes.

## Estado desta versão

- [x] Importar módulos MyBible SQLite (`.SQLite3`, `.sqlite`, `.db`) pelo seletor de arquivos do iOS.
- [x] Validar a estrutura básica (`info`, `books`, `verses`) antes de importar.
- [x] Manter módulos importados em `Documents/Modules`.
- [x] Listar módulos, selecionar o módulo ativo e removê-lo.
- [x] Listar os livros existentes no módulo (incluindo módulos parciais).
- [x] Navegar entre capítulos e exibir os versículos.
- [x] Remover os marcadores Strong da visualização normal, sem alterar o arquivo original.
- [x] Pesquisar palavras e expressões no módulo ativo.
- [x] Marcar e desmarcar versículos favoritos; persistir os favoritos localmente.
- [x] Importar e consultar comentários, dicionários e devocionais.
- [x] Temas `.theme.json` (cores de dia/noite, fonte e tamanho na leitura).
- [x] Sincronizar módulos e temas por um bot do Telegram (até 20 MB por arquivo).
- [x] Abrir as referências bíblicas (links `B:`) dos módulos de estudo: tocar numa referência em comentários, dicionários ou devocionais abre o livro/capítulo/versículo no módulo ativo (formatos `B:470 1:1`, `B:10 1.1`, `B:10 2.0`, `B:230 51` e intervalos), rolando até o versículo. Resultados de pesquisa também abrem no leitor.
- [x] Exibir detalhes Strong ao tocar nas palavras: a palavra ligada a cada marcador `<S>número</S>` fica sublinhada e tocável (o número continua fora do texto corrido); o detalhe consulta os dicionários importados pelo código (ex.: `G3056`/`H430`) e, sem verbete, explica o código. Links `S:` dos módulos de estudo abrem o mesmo detalhe.
- [x] Notas, destaques, histórico e sincronização: segurar um versículo permite adicionar/editar nota e destacar em 5 cores; favoritos, notas, destaques e histórico de leitura (últimas 100 visitas) ficam na aba Salvos e reabrem no leitor. Tudo persiste localmente e pode ser exportado/importado em JSON (Ajustes → Meus dados) ou sincronizado enviando esse JSON ao bot do Telegram (mesclagem pelo registro mais recente).
- [x] Refinar temas, tipografia e demais recursos do MyBible Android: aparência sépia além de dia/noite, escolha de fonte (tema, iOS, serifada, arredondada, monoespaçada, Tahoma), ajustes persistentes de tamanho, espaçamento entre linhas/versículos e margem lateral, com prévia em Ajustes; os textos de estudo acompanham tamanho e sépia.

## Importar o módulo ACF+

O projeto não incorpora o texto bíblico ao aplicativo. No iPhone:

1. Salve `ACF+.zip` no app Arquivos.
2. Toque no ZIP para descompactá-lo.
3. Abra o MyBible MP iOS e entre em **Bíblias**.
4. Toque em **Importar módulo** e selecione `ACF+.SQLite3` dentro da pasta extraída.
5. Abra **Leitura**. O módulo ACF+ fornecido contém o Novo Testamento (27 livros).

O importador copia o banco para a área privada do aplicativo. O arquivo original não é modificado.

## Compilar pelo GitHub Actions

1. Crie um repositório privado no GitHub.
2. Envie todo o conteúdo desta pasta para a raiz do repositório.
3. Abra **Actions** e execute **Build iOS IPA** (ou faça push na branch `main`).
4. Baixe o artefato `MyBibleMP-unsigned-IPA` da execução concluída.

O workflow usa um runner macOS hospedado pelo GitHub, XcodeGen e Xcode para gerar um IPA sem assinatura. A importação e execução no LiveContainer precisam ser verificadas no dispositivo; o build sem assinatura não garante, por si só, compatibilidade com todas as versões do LiveContainer/iOS.

## Estrutura técnica

- `BibleDatabase.swift`: acesso SQLite somente leitura, inspeção, consulta de livros/capítulos/versículos, pesquisa e formatação de texto.
- `BibleLibraryStore.swift`: biblioteca local, importação e favoritos persistentes.
- `UserDataStore.swift`: notas, destaques, histórico e exportação/importação em JSON.
- `BibleReferenceStore.swift`: referência atual e navegação por links `B:`.
- `StrongViews.swift`: detalhe dos números de Strong.
- `StudyViews.swift`: painel de estudo e HTML dos módulos (links `B:`/`S:` tocáveis).
- `Themes.swift`/`SettingsView.swift`: temas `.theme.json`, aparência e tipografia.
- `MainTabView.swift`: interface SwiftUI.
- `project.yml`: configuração do XcodeGen.
- `.github/workflows/build-ipa.yml`: compilação e empacotamento do IPA.

## Direitos e conteúdo

Use apenas módulos que você tenha direito de utilizar. O aplicativo importa os arquivos fornecidos pelo próprio usuário e não redistribui traduções bíblicas. Os recursos extraídos do APK são mantidos como referência de desenvolvimento; verifique licenças antes de redistribuí-los.
