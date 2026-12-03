# Product Designer Agent

Este projeto de exemplo demonstra como criar um agente de design de produtos usando o Google ADK.

## Descrição do Projeto

O agente é projetado para interagir com os usuários para criar produtos de impressão 3D. Ele coleta informações sobre o tipo de produto, tema e detalhes, e então usa um sub-agente para criar o design do produto.

## Sub-agentes

O agente principal usa uma equipe de sub-agentes para realizar o design do produto:

*   **`ideation_agent`**: Especialista em criar ideias de produtos para impressão 3D.
*   **`image_prompt_agent`**: Especialista em criar prompts para gerar imagens de produtos.
*   **`visualization_agent`**: Especialista em criar imagens das ideias de produtos.
*   **`design_team`**: Um agente sequencial que orquestra os agentes de ideação, prompt de imagem e visualização.

## Variáveis de Ambiente

Antes de executar a aplicação, você precisará configurar as seguintes variáveis de ambiente. Crie um arquivo `.env` na raiz do projeto e adicione as seguintes variáveis:

```
# Para o ADK
GOOGLE_GENAI_USE_VERTEXAI=1
GOOGLE_CLOUD_PROJECT=your-project-id
GOOGLE_CLOUD_LOCATION=your-cloud-region

# Para a aplicação Flask
PROJECT_ID=your-project-id
REGION=your-region
ENGINE_ID=your-reasoning-engine-id
```

## Como executar o desenvolvimento do agente (adk web)

Para iniciar o ambiente de desenvolvimento do agente, execute o seguinte comando:

```bash
./scripts/dev.sh
```

Isso iniciará o servidor da web do ADK e permitirá que você interaja com o agente em um ambiente de desenvolvimento.

## Como testar o frontend (python app.py)

Para testar o frontend, você precisará ter o Python e as dependências instaladas.

1.  Instale as dependências:

    ```bash
    pip install -r cmd/app/requirements.txt
    ```

2.  Execute a aplicação Flask:

    ```bash
    python cmd/app/app.py
    ```

Isso iniciará um servidor da web local e você poderá interagir com o agente por meio de uma interface da web.

## Como fazer o deploy em produção

O script `deploy.sh` é usado para implantar o agente e o frontend. Por padrão, ele resolve automaticamente o projeto do mês corrente seguindo o template `bill-arki1-<yy>-<mm>` (por exemplo, `bill-arki1-26-12`), podendo ser sobrescrito com `--project` ou `PROJECT_ID`.

### Implantando o Agente

```bash
./scripts/deploy.sh agent
```

### Implantando o Frontend

```bash
./scripts/deploy.sh frontend
```

### Implantando Tudo (Agente + Frontend)

```bash
./scripts/deploy.sh all
```

Para validar comandos sem aplicar alterações, utilize `--dry-run`:

```bash
./scripts/deploy.sh --dry-run all
```

## Testes Automatizados

*   **Testes unitários offline (CI):** valida sintaxe shell, compilação Python, estrutura/callbacks do agente, rotas Flask com mocks e resolução do projeto mensal:

    ```bash
    ./scripts/test.sh unit
    ```

*   **Teste E2E com Vertex AI:** executa uma conversa real via `adk run`:

    ```bash
    ./scripts/test.sh e2e
    ```

## CI/CD (GitHub Actions + Cloud Build)

O fluxo de entrega contínua combina validação rápida no GitHub Actions com testes completos e deploy no Google Cloud Build:

1.  **CI (`.github/workflows/ci.yml`):** acionado a cada commit/push em branches e Pull Requests; executa `./scripts/test.sh unit` e `./scripts/deploy.sh --dry-run all`.
2.  **CD (`.github/workflows/cd.yml` + `cloudbuild.yaml`):** acionado ao enviar uma tag `v*` (ou manualmente via `workflow_dispatch`); resolve o projeto mensal `bill-arki1-<yy>-<mm>`, autentica via Workload Identity Federation e submete o `cloudbuild.yaml` no projeto alvo.
3.  **Cloud Build (`cloudbuild.yaml`):** executa testes unitários, validação do plano de deploy, teste E2E via `adk run`, deploy do Agent Engine e Cloud Run com `./scripts/deploy.sh all`, e verificação pós-deploy da URL do Cloud Run.

### Configuração inicial do projeto mensal

Para habilitar as APIs, permissões IAM e Workload Identity Federation no projeto do mês corrente e sincronizar as variáveis do GitHub Actions:

```bash
export CLOUDSDK_CONFIG='/home/ronoaldo/.config/gcloud-profiles/arki1'
./scripts/setup-cicd.sh --sync-github
```
