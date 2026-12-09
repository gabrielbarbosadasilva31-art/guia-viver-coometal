# 🏘️ Guia Viver Coometal

**Guia de serviços, classificados ("Desapega") e mapa interativo para um condomínio de casas com 446 moradias em Viamão/RS.**

Projeto real, em uso, feito para resolver um problema do dia a dia: no grupo de WhatsApp do condomínio, os anúncios de vendas e serviços se perdiam em minutos e ninguém sabia quem fazia o quê. O guia junta tudo num "app pelo link", gratuito para os moradores, que funciona em qualquer celular sem precisar instalar nada.

🔗 **Demonstração (com dados de exemplo):** https://vivercoometal-demo.pages.dev

![Telas do Guia Viver Coometal](docs/capa.png)

---

## ✨ Funcionalidades

| Para os moradores | Para o organizador |
|---|---|
| **Desapega:** anunciar com foto, preço e casa; busca e filtro por categoria | **Área do organizador** protegida por senha |
| Anúncio sai do ar sozinho em 15 dias ou com **"Já vendi"** | Cadastro de vizinhos do guia de serviços |
| **Guia de serviços** com status **"Aberto agora"** calculado pelo horário | Moderação: tirar anúncios inadequados |
| **Mapa** desenhado a partir da planta oficial, com as **446 casas numeradas** | Avisos do condomínio na tela inicial |
| Digitar o número da casa e o app descobre a rua e posiciona o ícone | Telefones e links úteis (portaria, boleto, regimento) |
| Contato direto pelo **WhatsApp** com mensagem pronta | Selo de **"Vizinho verificado"** |
| Favoritos, busca tolerante ("mecânico" acha "mecânica") | |

## 🛠️ Tecnologias

- **Front-end:** HTML, CSS e JavaScript puros, num único arquivo, sem frameworks e sem etapa de build. Interface mobile-first, com modo escuro automático.
- **Mapa:** SVG gerado em JavaScript a partir das coordenadas de cada casa, extraídas da planta do condomínio, com zoom e busca por número.
- **Back-end:** [Supabase](https://supabase.com), com PostgreSQL, API REST, Storage para as fotos e funções em PL/pgSQL.
- **Hospedagem:** Cloudflare Pages (site estático), com cabeçalhos de segurança via `_headers`.
- **Fotos:** redimensionadas no próprio celular (canvas → JPEG) antes do envio, para economizar dados e armazenamento.

## 🧱 Arquitetura

```mermaid
flowchart LR
    A[Celular do morador] -->|abre o link| B[Site estático<br/>Cloudflare Pages]
    B -->|leitura: REST| C[(PostgreSQL<br/>Supabase)]
    B -->|escrita: só via funções RPC| C
    B -->|upload de fotos| D[Supabase Storage]
    B -->|contato| E[WhatsApp]
```

- O site **nunca grava direto nas tabelas**. Toda escrita passa por funções `SECURITY DEFINER`, que validam os dados.
- A leitura pública usa uma *view* que esconde campos sensíveis (como o código secreto de cada anúncio).
- Quem posta um anúncio recebe um **token** que fica só no celular dele. Sem ele, ninguém marca o anúncio como vendido.

## 🔒 Segurança

Antes do lançamento fiz uma revisão tentando atacar o próprio sistema. Corrigi o que encontrei:

| Risco | Proteção aplicada |
|---|---|
| **XSS** por endereço de foto manipulado | `CHECK` no banco aceitando só URLs do próprio Storage, com validação repetida no front |
| Injeção de HTML nos textos | Todo conteúdo do usuário passa por *escape* antes de ir para a tela |
| **Spam** de anúncios por script | Limite por IP (hash), por WhatsApp e global, checado dentro da função |
| Encher o armazenamento | Política no Storage com limite de uploads por hora e só JPEG de até 1 MB |
| **Força bruta** na senha do organizador | Senha com hash bcrypt (`pgcrypto`) e bloqueio de 15 min após 8 erros |
| Escrita direta nas tabelas | RLS ativo em todas as tabelas, sem políticas de escrita para usuários anônimos |
| *Clickjacking* e carregamento de terceiros | `Content-Security-Policy`, `X-Frame-Options: DENY`, `nosniff` |

> A chave usada no front é a **chave pública** (*publishable*) do Supabase, feita para ficar exposta. Ela só permite o que as regras do banco deixam.

## 📁 Estrutura

```
site/            -> versão oficial (index.html + _headers), ligada ao banco
demo/            -> versão de demonstração, com dados de exemplo salvos no navegador
database/
  schema.sql     -> tabelas, view, funções e políticas
  seguranca.sql  -> reforços de segurança (rodar depois do schema)
docs/            -> capturas de tela
```

## 🚀 Como rodar

1. Crie um projeto no Supabase e rode `database/schema.sql` e depois `database/seguranca.sql` no SQL Editor.
2. Em `site/index.html`, troque `SB_URL` e `SB_KEY` pelo endereço e pela chave pública do seu projeto.
3. Publique a pasta `site/` em qualquer hospedagem estática (Cloudflare Pages, Netlify, GitHub Pages).
4. Abra o site, vá em **Anunciar serviço › Área do organizador** e crie a senha no primeiro acesso.

A pasta `demo/` funciona sozinha: é só abrir o `index.html` no navegador.

## 📸 Telas

| Início | Desapega | Mapa | Anúncio | Vizinho | Vender |
|---|---|---|---|---|---|
| ![](docs/01-inicio.png) | ![](docs/02-desapega.png) | ![](docs/04-mapa.png) | ![](docs/03-anuncio.png) | ![](docs/05-vizinho.png) | ![](docs/06-vender.png) |

## 💡 O que aprendi

- Levantar um problema real com os usuários e transformar em requisitos (incluindo acessibilidade para moradores idosos).
- Modelar um banco relacional com regras de acesso (RLS) e lógica no servidor.
- Pensar em segurança desde o início: validação dos dois lados, limites de uso e testes de ataque.
- Publicar e manter um sistema em produção com custo zero.

---

Desenvolvido por **Gabriel Barbosa da Silva**, estudante de Análise e Desenvolvimento de Sistemas, com apoio de IA (Claude) na programação. Levantamento das necessidades, decisões do produto, testes com usuários, publicação e manutenção feitos por mim.
