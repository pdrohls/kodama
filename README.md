<img src="docs/capa.png" alt="Kodama: a busca lista links salvos e mostra a prévia de um site">

# Kodama

App da barra de menus do Mac que salva links no seu Notion e encontra os que você já salvou. A IA roda no próprio Mac: sem assinatura, sem API paga.

> *A macOS menu bar app that saves links to your own Notion database and finds them again in plain language, using a local AI model. The interface is in Brazilian Portuguese.*

## O que ele faz

- **Salva:** cole um link e aperte Enter. O Kodama lê a página e preenche título, descrição, tags, ícone e ano.
- **Usa a sua anotação:** escreva algo como "ilustrações em domínio público" e a IA junta isso com o que descobriu no site.
- **Procura:** descreva o que precisa, como "preciso de um background", e ele lista os links. ⌘↩ abre até 5 de uma vez.
- **Mostra o site:** pare o mouse em um resultado para ver um print da página. O print fica guardado como capa no Notion.
- **Exclui:** clique com o botão direito em um resultado. O link vai para a lixeira do Notion, e dá para desfazer.

<img src="docs/salvar.png" alt="Tela de salvar, com título, descrição e tags preenchidos" width="420">

## Instalar

Você precisa de um Mac com macOS 26 ou mais novo e do [Xcode](https://apps.apple.com/app/xcode/id497799835) 26 ou mais novo.

```bash
git clone https://github.com/pdrohls/kodama.git
cd kodama
./scripts/instalar.sh
```

O script compila o app, instala em Aplicativos e abre. Procure o rostinho na barra de menus. Para atualizar, rode `git pull` e o script de novo.

## Conectar ao Notion

1. Crie uma base no Notion com estas propriedades, com os nomes exatamente assim:

   | Nome | Tipo |
   | --- | --- |
   | `Nome` | Título |
   | `Description` | Texto |
   | `Tags` | Seleção múltipla |
   | `URL` | URL |
   | `Ano` | Selecionar |

   Crie também as tags que você quer usar. O Kodama escolhe entre elas e não inventa novas.
2. Em [Conexões do Notion](https://www.notion.so/profile/integrations), crie uma conexão interna com permissão para ler, inserir e atualizar conteúdo.
3. Na aba de acesso da conexão, libere a página onde está a base.
4. Clique no Kodama, cole a chave secreta e conecte.

## IA local

Sem um modelo, o Kodama já funciona: a descrição vem do próprio site, e as tags, dos seus links parecidos. Com um modelo, ele escreve as descrições em português e entende melhor as buscas.

1. Instale o [Ollama](https://ollama.com/download), que é gratuito.
2. Baixe o Gemma 4, de uns 6 GB:

   ```bash
   ollama pull gemma4:e4b-it-qat
   ```

O Kodama encontra o modelo sozinho e abre o Ollama quando precisa. Em Macs com menos de 16 GB de memória, prefira `gemma4:e2b-it-qat`. Se não houver Ollama, ele usa o modelo da Apple, quando o macOS oferece.

## Privacidade

- A chave do Notion fica nas Chaves do macOS. Ela não é gravada em arquivo nem faz parte deste código.
- O app fala com o Notion, com os sites que você salva e com o modelo no seu Mac. Não há servidor do Kodama nem coleta de dados.
- O Mac guarda uma cópia da lista de links em `~/Library/Application Support/Kodama` e dos prints em `~/Library/Caches/Kodama`.

## Desenvolvimento

```bash
swift test                  # testes rápidos
KODAMA_REDE=1 swift test    # inclui páginas reais
KODAMA_IA=1 swift test      # inclui o modelo instalado no Mac
```

`Sources/KodamaCore` tem a lógica: leitura de páginas, Notion, IA e busca. `Sources/Kodama` tem a interface em SwiftUI.

A ideia para o futuro é salvar imagens também e navegar por elas em um canvas.

## Licença

[MIT](LICENSE)
