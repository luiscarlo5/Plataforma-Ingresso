# Loja de Ingressos para Jogos de Futebol - Docker Compose

Trabalho Prático 2 da disciplina **Desenvolvimento de Software para Nuvem (UFC)**: implantação com **Docker e Docker Compose**, trocando os serviços gerenciados da AWS (Trabalho 1) por containers.  
**Professores:** Dr. Paulo A. L. Rego e Dr. Fernando Antonio Mota Trinta  

> O Trabalho 1 (AWS + Terraform) foi removido deste repositório. O código dele continua no histórico do git (`git show 285a6f5:infra/main.tf`) e a migração está resumida em [Do Trabalho 1 para o Trabalho 2](#do-trabalho-1-para-o-trabalho-2).

---

## Visão Geral

Plataforma para venda de ingressos de jogos de futebol com controle atômico de estoque, cache em memória, processamento assíncrono (banners, PDF e e-mail) e auditoria em banco NoSQL, tudo subindo com **um único comando**.

### Funcionalidades

- **Setores com preço próprio** (Arquibancada Norte e Sul, Cadeira Central, Camarote) escolhidos num **mapa clicável do estádio**.
- **Reserva temporária de 10 minutos** no checkout: os ingressos saem do estoque ao reservar e voltam sozinhos se a compra não for confirmada (cronômetro na tela).
- **Ingresso em PDF com QR code assinado**, gerado em segundo plano pelo worker e guardado de forma privada no MinIO (a API entrega o arquivo depois de validar o token).
- **E-mail de confirmação** com o link do ingresso, gerado pelo worker a partir de uma fila do RabbitMQ (gravado na caixa de saída local `/data/outbox`).
- **Meus ingressos**: cada torcedor vê só as próprias compras e baixa os PDFs.
- **Painel admin** (acesso apenas pelo endereço `/admin`): CRUD de jogos e setores, pedidos, auditoria (DynamoDB), status dos serviços e gerador de carga.

---

## Arquitetura (Trabalho 2)

```mermaid
flowchart LR
    User["Navegador"] -->|":8080"| Nginx

    subgraph FN ["frontend-net"]
        Nginx["frontend\n(nginx)"]
    end

    subgraph BN ["backend-net"]
        Backend["backend\n(API Express)"]
        Worker["worker\n(node worker.js)"]
        PG[("PostgreSQL\npedidos, eventos, usuários")]
        Redis[("Redis\ncache")]
        RMQ{{"RabbitMQ\nfanout + 3 filas + DLQs"}}
        MinIO[("MinIO\nbanners e PDFs")]
        Dyn[("DynamoDB\nauditoria NoSQL")]
    end

    Nginx -->|"/events /orders /auth ..."| Backend
    Nginx -->|"GET /files/banners/*"| MinIO
    Backend --> PG
    Backend --> Redis
    Backend --> MinIO
    Backend --> Dyn
    Backend -->|"publica PEDIDO_CONFIRMADO e banner"| RMQ
    RMQ -->|"tickets.tasks, notifications.tasks, banner.tasks"| Worker
    Worker --> PG
    Worker --> MinIO
    Worker --> Dyn
```

**Fluxo de uma compra:** o navegador chama o nginx, que repassa a API; a API grava o pedido no PostgreSQL (UPDATE atômico do estoque), registra a ação no DynamoDB, invalida o cache no Redis e publica `PEDIDO_CONFIRMADO` no exchange fanout `order.events` do RabbitMQ. A mesma mensagem chega às filas `tickets.tasks` e `notifications.tasks`; o worker gera o PDF com QR code (salva em `tickets/` no MinIO, privado) e grava o e-mail. A API responde sem esperar nada disso.

## Conformidade com os Requisitos (Trabalho 2)

| Requisito | Tecnologia | Como foi implementado |
| :--- | :--- | :--- |
| **Banco relacional** (substitui RDS) | **PostgreSQL 16** em container | Serviço `postgres` com volume `pgdata`, healthcheck (`pg_isready`) e **sem porta publicada**. O esquema (`schema.sql`) é aplicado no boot da API, com *advisory lock* e carga inicial. Não existe fallback para arquivo: sem o banco a API não sobe. |
| **Armazenamento de objetos** (substitui S3) | **MinIO** em container | Serviço `minio` com volume `miniodata`. Bucket único: `banners/*` público (só leitura, via nginx) e `tickets/*` privado (a API entrega o PDF depois de validar o token). Bucket e política criados pela API no boot. |
| **Mensageria** (substitui SNS/SQS) | **RabbitMQ 3.13** em container | Exchange fanout `order.events` → filas `tickets.tasks` e `notifications.tasks`; fila `banner.tasks`; DLQs (`*.dlq`) via exchange `dlx`. Mensagens persistentes, confirmação do produtor, ack/nack e nova tentativa no worker. |
| **NoSQL** (mantido) | **DynamoDB** (DynamoDB Local em container, ou o da AWS) | Auditoria de todas as ações do CRUD. A API cria a tabela e o índice `by-time` no boot (`ensureTable`). Veja [DynamoDB](#dynamodb-local-ou-aws). |
| **Dockerfiles** | backend, worker e frontend | `backend/Dockerfile` (multi-stage, usuário não-root) é usado pela API **e** pelo worker; `frontend/Dockerfile` (nginx). |
| **Docker Compose** | `docker-compose.yml` | 8 serviços, 2 redes (`backend-net`, `frontend-net`), volumes nomeados, `depends_on` com `condition: service_healthy` e `restart: unless-stopped`. |
| **Cache** | Redis em container | Listagem de jogos e estoque (`events:list`), invalidado a cada compra. |
| **Kubernetes** (extra) | `k8s/app.yaml` + kind | Um Deployment por serviço; Services **ClusterIP** para tudo e **NodePort** (30080) só no frontend; senhas num **Secret** criado a partir do `.env` (fora do Git) e configurações num **ConfigMap**. Veja [Kubernetes](#kubernetes-pontuação-extra). |

---

## Estrutura do Repositório

```text
├── backend/
│   ├── Dockerfile           # Imagem única da API e do worker (multi-stage, usuário não-root)
│   ├── server.js            # Ponto de entrada: sobe o Express (src/app.js) e inicializa os serviços
│   ├── worker.js            # Worker: consome as filas do RabbitMQ (banner, PDF, e-mail)
│   ├── schema.sql           # Esquema relacional (PostgreSQL) - fonte única
│   ├── test-api.test.js     # Testes automatizados da API e do Worker (Node test runner)
│   ├── package.json         # Dependências (Express, pg, amqplib, redis, sharp, SDK S3/DynamoDB)
│   └── src/                 # Arquitetura MVC, um módulo (pasta) por CRUD
│       ├── app.js           # Monta o Express: middlewares + rotas de cada módulo
│       ├── bootstrap.js     # Inicialização (Redis, PostgreSQL, RabbitMQ, MinIO, DynamoDB)
│       ├── config/          # Variáveis de ambiente e caminhos
│       ├── lib/             # Infra compartilhada: db (PostgreSQL), cache (Redis), storage (MinIO), queue (RabbitMQ), notifier (e-mail local)
│       ├── middlewares/     # auth (JWT/admin), upload (multer), errorHandler
│       └── modules/
│           ├── events/      # CRUD de jogos: model, controller, routes, validation
│           ├── orders/      # Compra (estoque atômico), listagem (admin) e "meus ingressos": model, controller, routes
│           ├── users/       # Cadastro e login de clientes: model, controller, routes, password
│           ├── auth/        # Login do administrador
│           ├── audit/       # Auditoria no DynamoDB: model, controller, routes
│           └── system/      # /health (healthcheck) e /stress (carga de CPU)
├── frontend/
│   ├── index.html           # Vitrine, login e checkout
│   ├── meus-ingressos.html / .js # Tela "Meus ingressos": pedidos do usuário logado
│   ├── admin.html / admin.js # Painel admin: CRUD, pedidos, auditoria, status dos serviços e teste de carga
│   ├── app.js               # Integração assíncrona da vitrine/checkout
│   ├── styles.css           # Estilos da loja e do painel admin
│   ├── Dockerfile           # nginx + site estático
│   └── default.conf.template # nginx: proxy da API e dos banners (MinIO)
├── loadtest/
│   ├── k6-elasticidade.js   # Teste de carga com k6 (relatório HTML)
│   └── README.md            # Como rodar o k6 contra o Compose
├── docker-compose.yml       # Stack completa do Trabalho 2 (8 serviços)
├── docker-compose.dev.yml   # Override: publica as portas dos serviços em 127.0.0.1 (dev/testes)
├── .env.example             # Variáveis do Compose (senhas, bucket, DynamoDB)
└── README.md                # Este documento
```

### Padrão MVC por módulo

Cada recurso fica em sua pasta em `backend/src/modules/<recurso>/` com:

| Camada | Arquivo | Responsabilidade |
| :--- | :--- | :--- |
| **Model** | `*.model.js` | Acesso a dados (PostgreSQL). Sem conhecer HTTP. |
| **Controller** | `*.controller.js` | Valida a entrada e orquestra model + MinIO + cache + auditoria + fila; monta a resposta. |
| **Routes** | `*.routes.js` | Liga URL/verbo HTTP aos controllers e aplica os middlewares (admin, usuário, upload). |
| **View** | `frontend/` | Interface web que consome a API JSON. |

Para criar um novo CRUD, crie a pasta do módulo e registre suas rotas em `src/app.js`.

---

## Modelo de dados (PostgreSQL)

O esquema fica em [backend/schema.sql](backend/schema.sql) e é aplicado pela API a cada inicialização (idempotente, com trava para várias réplicas subirem juntas).

```mermaid
erDiagram
    events ||--o{ sectors : "tem (CASCADE)"
    events ||--o{ reservations : "recebe (CASCADE)"
    sectors ||--o{ reservations : "reserva lugares de (CASCADE)"
    users ||--o{ orders : "compra (SET NULL)"
    events ||..o{ orders : "histórico (sem FK)"
    sectors ||..o{ orders : "histórico (sem FK)"

    events {
        varchar id PK
        varchar team_home
        varchar team_away
        varchar stadium
        timestamptz event_date
        text banner_url
        text thumbnail_url
    }
    sectors {
        varchar id PK
        varchar event_id FK
        varchar code "norte, sul, central, camarote"
        numeric price "maior que 0"
        int capacity
        int available "nunca negativo"
    }
    reservations {
        varchar id PK
        varchar event_id FK
        varchar sector_id FK
        varchar customer_email
        int quantity
        varchar status "active, converted, expired, cancelled"
        timestamptz expires_at
    }
    orders {
        varchar id PK
        varchar user_id FK
        varchar event_id "snapshot"
        varchar event_name "snapshot"
        varchar sector_id "snapshot"
        varchar sector_name "snapshot"
        numeric unit_price
        int quantity
        numeric total
        varchar ticket_status "pending, queued, ready, failed"
    }
    users {
        varchar id PK
        varchar email UK
        varchar password_hash
    }
```

- **Estoque por setor:** a compra e a reserva baixam `sectors.available` com um `UPDATE ... WHERE available >= quantidade`, de forma atômica. Duas compras simultâneas nunca vendem o mesmo lugar, e o `CHECK (available >= 0)` é a última barreira.
- **Reservas** vencem em 10 minutos. O worker devolve o estoque, e cada reserva é devolvida uma única vez, porque só sai do status `active` uma vez.
- **Pedidos são histórico:** guardam o nome do jogo, do setor e o preço do momento da compra, sem chave estrangeira para `events` e `sectors`. Excluir um jogo não apaga as vendas. A ligação com o cliente (`user_id`) usa `ON DELETE SET NULL` pelo mesmo motivo.
- `events.price` e `events.available` são os valores informados ao criar o jogo e só servem para gerar os setores. O preço "a partir de" e o estoque mostrados na loja vêm de `sectors`.
- A **auditoria** não fica aqui. Ela vai para o DynamoDB (tabela `stadium-audit-logs`).

---


## Executar com Docker Compose

Sobe tudo com um único comando: **PostgreSQL**, **RabbitMQ**, **MinIO** e **DynamoDB Local** (substituem RDS, SNS/SQS, S3 e o DynamoDB gerenciado), mais Redis, backend (API), worker e frontend (nginx).
Pré-requisitos: Docker e Docker Compose v2.

```bash
git clone <url-do-repositorio> && cd LojaArenaCastelao
cp .env.example .env          # troque as senhas e o JWT_SECRET
docker compose up --build -d
docker compose ps             # todos "healthy" (o worker e o frontend ficam "Up")
```

Acesse **http://localhost:8080** (loja) e **http://localhost:8080/admin** (painel, senha = `ADMIN_PASSWORD`).

| Serviço | Imagem | Rede | Observação |
|---|---|---|---|
| `postgres` | `postgres:16-alpine` | `backend-net` | volume `pgdata`; **sem porta publicada** no host |
| `dynamodb` | `amazon/dynamodb-local` | `backend-net` | volume `dynamodata`; a API cria a tabela e o índice no boot; **sem porta publicada** |
| `minio` | `chainguard/minio` | `backend-net`, `frontend-net` | volume `miniodata`; bucket `stadium-files` criado pela API no boot; console em http://localhost:9001 (usuário/senha do `.env`). O `minio/minio` saiu do Docker Hub, por isso a imagem da Chainguard |
| `rabbitmq` | `rabbitmq:3.13-management-alpine` | `backend-net` | volume `rabbitmqdata`; painel de gestão em http://localhost:15672 (usuário/senha do `.env`) |
| `redis` | `redis:7-alpine` | `backend-net` | cache |
| `backend` | `backend/Dockerfile` | `backend-net`, `frontend-net` | espera todos os serviços acima saudáveis; cria o esquema (`schema.sql`), os jogos iniciais, o bucket e a tabela no 1º boot |
| `worker` | mesma imagem do backend (`node worker.js`) | `backend-net` | consome as filas do RabbitMQ (PDF, e-mail, banner); espera os serviços e o backend saudáveis |
| `frontend` | `frontend/Dockerfile` (nginx) | `frontend-net` | serve o site e repassa a API para o `backend` e os banners para o MinIO; única porta publicada para o público: 8080 |

Comandos úteis:
```bash
docker compose logs -f backend worker                                  # logs
docker compose exec postgres sh -c 'psql -U $POSTGRES_USER -d $POSTGRES_DB -c "select * from orders;"'
curl -s localhost:8080/health                                          # status de cada serviço
docker compose down        # para os serviços, mantém os dados (volumes)
docker compose down -v     # para e APAGA os dados
```

Para rodar a API/testes fora do Docker, com os serviços em containers:
`docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d postgres redis rabbitmq minio dynamodb` (publica 5432/6379/5672/9000/8000 só em 127.0.0.1).

**Filas (RabbitMQ):** a compra publica `PEDIDO_CONFIRMADO` no exchange fanout `order.events`, que entrega a mesma mensagem às filas `tickets.tasks` (PDF) e `notifications.tasks` (e-mail); `banner.tasks` redimensiona banners. Cada fila tem uma DLQ (`*.dlq`) para mensagens ilegíveis ou rejeitadas. Se o RabbitMQ cair e voltar, o worker se reinscreve sozinho.

**Arquivos (MinIO):** um bucket com dois prefixos. `banners/*` (original e miniatura) tem leitura anônima e o nginx o expõe em `/files/banners/` (só `GET`). `tickets/*` (PDF do ingresso) é privado: só a API lê do MinIO e entrega o PDF depois de validar o token do dono. O código usa o `@aws-sdk/client-s3` com `endpoint` e `forcePathStyle`, porque o MinIO fala o protocolo S3.

### DynamoDB: Local ou AWS

O DynamoDB guarda só a **auditoria** (tipo da ação, dados manipulados e horário). Cada item tem `pk = 'AUDIT'`, para entrar no índice global `by-time` (`pk` + `timestamp`) e permitir listar os registros mais recentes em ordem (um `Scan` não garante ordem). O painel admin lê esses registros em `/audit-logs`.

- **Padrão (Compose):** o container `dynamodb` (DynamoDB Local, mesma API do serviço da AWS). Não precisa de conta nem de credenciais reais; os dados persistem no volume `dynamodata`.
- **DynamoDB real na AWS:** no `.env`, deixe `DYNAMODB_ENDPOINT=` vazio e preencha `AWS_REGION`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` (e `AWS_SESSION_TOKEN` no AWS Academy, onde as credenciais expiram). A API cria a tabela `DYNAMODB_TABLE_NAME` sozinha. As credenciais ficam só no `.env`, que não vai para o repositório.

```bash
# conferir a auditoria direto no DynamoDB Local
docker compose exec backend node -e "
const {DynamoDBClient}=require('@aws-sdk/client-dynamodb');const {DynamoDBDocumentClient,ScanCommand}=require('@aws-sdk/lib-dynamodb');
DynamoDBDocumentClient.from(new DynamoDBClient({region:'us-east-1',endpoint:process.env.DYNAMODB_ENDPOINT}))
  .send(new ScanCommand({TableName:process.env.DYNAMODB_TABLE_NAME})).then(r=>console.log(r.Count,'itens'))"
```

---

## Evidências de funcionamento

Capturas da execução com `docker compose up`, todas em [`docs/prints/`](docs/prints/). E-mails e o token de download foram desfocados.

### Infraestrutura no ar

| Evidência | Captura |
|---|---|
| Os 8 containers em execução, com `healthy` nos serviços que têm healthcheck | ![docker compose ps](docs/prints/01-compose-ps.png) |
| `curl localhost:8080/health`: a API responde pelo nginx e informa o estado de cada serviço | ![health](docs/prints/02-health.png) |

### A aplicação funcionando (nginx → API → PostgreSQL)

| Evidência | Captura |
|---|---|
| Vitrine de jogos servida pelo container do nginx (`localhost:8080`) | ![vitrine](docs/prints/03-vitrine.png) |
| Cadastro do torcedor (o usuário é gravado no PostgreSQL) | ![cadastro](docs/prints/05-cadastro.png) |
| Mapa do estádio: cada setor com preço e estoque próprios | ![escolha do setor](docs/prints/06-escolha-setor.png) |
| Revisão do pedido: ingressos reservados por 10 minutos | ![revisão](docs/prints/07-revisao-reserva.png) |
| Compra confirmada: a API grava o pedido e publica `PEDIDO_CONFIRMADO` no RabbitMQ | ![compra confirmada](docs/prints/08-compra-confirmada.png) |
| Ingresso em PDF com QR code, gerado pelo worker e guardado no MinIO | ![ingresso em PDF](docs/prints/09-ingresso-pdf.png) |
| Estoque por setor: o Camarote mostra "Últimos 3" | ![camarote](docs/prints/10-camarote-estoque.png) |
| Segunda compra confirmada, com o e-mail gravado na caixa de saída | ![segunda compra](docs/prints/11-compra-camarote-confirmada.png) |

### Os serviços exigidos pela atividade

| Serviço | Evidência | Captura |
|---|---|---|
| **PostgreSQL** | Beekeeper Studio conectado ao container, com um `JOIN` entre `orders` e `events` | ![postgres](docs/prints/04-postgres-beekeeper.png) |
| **RabbitMQ** | Painel de gestão: 6 filas e 3 consumidores | ![rabbitmq](docs/prints/12-rabbitmq.png) |
| **MinIO** | Bucket `stadium-files` com `banners/` (público) e `tickets/` (privado) | ![bucket](docs/prints/13-minio-bucket.png) |
| **MinIO** | Um PDF por pedido em `tickets/` | ![tickets](docs/prints/14-minio-tickets.png) |
| **MinIO** | Miniatura gerada pelo worker em `banners/processed/` | ![banner](docs/prints/15-minio-banner.png) |
| **DynamoDB** | Aba *Auditoria* do painel admin: `READ`, `CREATE`, `ORDER`, `TICKET_PDF_GENERATED`, `EMAIL_SENT` | ![auditoria](docs/prints/18-admin-auditoria.png) |

### Painel administrativo

| Evidência | Captura |
|---|---|
| CRUD de jogos: o status `completed` mostra que o worker já processou cada banner | ![jogos](docs/prints/16-admin-jogos.png) |
| Pedidos lidos do PostgreSQL | ![pedidos](docs/prints/17-admin-pedidos.png) |

---

## Kubernetes (pontuação extra)

Os mesmos serviços do Compose rodam num cluster local [kind](https://kind.sigs.k8s.io/) (Kubernetes dentro do Docker), usando os manifests de [`k8s/`](k8s/):

- **Deployments**: `postgres`, `redis`, `rabbitmq`, `minio`, `dynamodb`, `backend`, `worker` e `frontend` (namespace `arena`).
- **Services**: `ClusterIP` para todos (só são alcançáveis dentro do cluster) e `NodePort` 30080 para o `frontend`, o único ponto de entrada.
- **Secret** `app-secrets`: criado com `kubectl` a partir do `.env`, que não vai para o Git. Os manifests só o referenciam (`secretKeyRef`/`envFrom`), sem nenhuma senha escrita neles. As URLs de conexão (`DATABASE_URL`, `RABBITMQ_URL`) são montadas no pod com `$(VAR)`.
- **ConfigMap** `app-config`: as configurações que não são segredo (endpoints, região, tabela do DynamoDB).

```bash
# 0. Pré-requisitos: Docker, kubectl e kind (https://kind.sigs.k8s.io/docs/user/quick-start/#installation)
# 1. Gerar as imagens (as mesmas do Compose)
docker compose build

# 2. Criar o cluster e carregar as imagens nele
kind create cluster --config k8s/kind-config.yaml
kind load docker-image lojaarenacastelao-backend:latest lojaarenacastelao-frontend:latest --name arena

# 3. Namespace, Secret (a partir do .env) e o resto da aplicação
kubectl create namespace arena
kubectl -n arena create secret generic app-secrets --from-env-file=.env
kubectl apply -f k8s/app.yaml

# 4. Acompanhar até todos ficarem Running/Ready (1 a 2 minutos)
kubectl -n arena get pods -w
```

Acesse **http://localhost:30080** (loja) e **http://localhost:30080/admin**.

```bash
kubectl -n arena get deploy,svc,configmap,secret   # Deployments e Services (NodePort/ClusterIP)
kubectl -n arena logs deploy/backend               # conexão com Postgres, Redis, RabbitMQ, MinIO e DynamoDB
kubectl -n arena logs deploy/worker -f             # consumo das filas (banner, PDF, e-mail)
kubectl -n arena port-forward svc/rabbitmq 15672   # painel do RabbitMQ em http://localhost:15672
kubectl -n arena port-forward svc/minio 9001       # console do MinIO em http://localhost:9001
kind delete cluster --name arena                   # apagar tudo
```

Por padrão o cluster usa o pod `dynamodb` (DynamoDB Local). Para usar o DynamoDB da AWS, troque `DYNAMODB_ENDPOINT` para `""` no ConfigMap, coloque as credenciais do Academy no `.env`, recrie o Secret (`kubectl -n arena delete secret app-secrets` e o comando do passo 3) e rode `kubectl apply -f k8s/app.yaml && kubectl -n arena rollout restart deployment`.

---

## Como Executar Localmente (sem containers para a aplicação)

### 1. Subir os serviços de apoio
O **PostgreSQL, o RabbitMQ e o MinIO são obrigatórios**: sem `DATABASE_URL`, `RABBITMQ_URL` e `MINIO_*` a API e o worker recusam subir (não existe mais modo em arquivo). O DynamoDB e o Redis são opcionais (sem `DYNAMODB_TABLE_NAME` a auditoria fica só em memória).
```bash
docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d postgres redis rabbitmq minio dynamodb   # exige o .env da raiz
cd backend && cp .env.example .env   # ajuste DATABASE_URL, RABBITMQ_URL, MINIO_* com as senhas do .env da raiz
                                     # e, para o DynamoDB Local: DYNAMODB_TABLE_NAME=stadium-audit-logs e DYNAMODB_ENDPOINT=http://localhost:8000
export $(grep -v '^#' .env | xargs)  # ou: node --env-file=.env server.js
```

### 2. Rodar a API e o Worker
```bash
cd backend
npm install

# Em um terminal, inicie a API:
npm start

# Em outro terminal, inicie o Worker:
npm run worker
```

Acesse a interface no navegador em: `http://localhost:3000`

### 3. Rodar os Testes Automatizados
```bash
cd backend
npm test
```
*Executa 20 testes: rotas da API, healthcheck, autenticação, validações, upload só de imagens, compras concorrentes por setor (nunca vende acima do estoque), setores, reserva temporária (confirmação, cancelamento, expiração e limpeza pelo worker), PDF + e-mail via fan-out, "Meus ingressos" (cada usuário só vê os próprios), log de auditoria, processamento do Worker e fluxo do MinIO (banner público, PDF privado). Exigem PostgreSQL, RabbitMQ e MinIO reais (`DATABASE_URL`, `RABBITMQ_URL`, `MINIO_ENDPOINT`, `MINIO_ACCESS_KEY`, `MINIO_SECRET_KEY`) e rodam com `ADMIN_PASSWORD` vazio e sem `NODE_ENV=production` (a rota de admin fica aberta só nos testes). Não rode o worker do Compose ao mesmo tempo: ele consumiria as mensagens dos testes. Não use o banco de dados da stack em uso: os testes limpam as filas.*

## Teste de carga (k6)

Com a stack no ar, o k6 gera carga de CPU no backend (`/stress`) e confere se a vitrine continua respondendo:

```bash
cd loadtest
BASE_URL=http://localhost:8080 ADMIN_PASSWORD='<ADMIN_PASSWORD do .env>' k6 run k6-elasticidade.js
```

Detalhes, parâmetros e relatório HTML em [loadtest/README.md](loadtest/README.md).

---

## Do Trabalho 1 para o Trabalho 2

O Trabalho 1 rodava na AWS (EC2 com Auto Scaling, ALB, RDS, ElastiCache, S3, DynamoDB, SNS/SQS e CloudWatch), provisionada com Terraform. No Trabalho 2 cada serviço gerenciado virou um container, exceto o NoSQL, que continua sendo o DynamoDB:

| Trabalho 1 (AWS) | Trabalho 2 (containers) |
| :--- | :--- |
| RDS PostgreSQL | `postgres` (PostgreSQL 16) |
| ElastiCache Redis | `redis` |
| S3 | `minio` (compatível com S3) |
| SNS + SQS + DLQ | `rabbitmq` (exchange fanout, filas e DLQs) |
| DynamoDB | DynamoDB Local (`dynamodb`) ou DynamoDB da AWS, via `.env` |
| EC2 + ALB | `backend`, `worker` e `frontend` (nginx) |
| Terraform | `docker-compose.yml` |
| Auto Scaling e CloudWatch | removidos da aplicação |

O Terraform original está no histórico do git, no commit `285a6f5` (pasta `infra/`).
