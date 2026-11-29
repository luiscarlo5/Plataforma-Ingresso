# Teste de carga com k6

O script `k6-elasticidade.js` gera carga de CPU no backend da stack do Docker Compose e mede se a vitrine
continua respondendo enquanto isso. Produz um **relatório HTML com gráficos** (requisições por segundo,
tempo de resposta, usuários virtuais).

## Instalar o k6

```bash
# Ubuntu (pacote oficial)
sudo gpg -k
sudo gpg --no-default-keyring --keyring /usr/share/keyrings/k6-archive-keyring.gpg \
  --keyserver hkp://keyserver.ubuntu.com:80 --recv-keys C5AD17C747E3415A3642D57D77C6C491D6AC1D69
echo "deb [signed-by=/usr/share/keyrings/k6-archive-keyring.gpg] https://dl.k6.io/deb stable main" \
  | sudo tee /etc/apt/sources.list.d/k6.list
sudo apt-get update && sudo apt-get install k6
```

Ou baixe o binário em https://github.com/grafana/k6/releases.

## Rodar

Com a stack no ar (`docker compose up -d`):

```bash
cd loadtest
BASE_URL=http://localhost:8080 \
ADMIN_PASSWORD='valor do ADMIN_PASSWORD do .env' \
K6_WEB_DASHBOARD=true \
K6_WEB_DASHBOARD_EXPORT=relatorio-k6.html \
k6 run k6-elasticidade.js
```

- `BASE_URL`: endereço do frontend (porta 8080 do nginx, que repassa a API).
- `ADMIN_PASSWORD`: a senha de admin do `.env` (a rota `/stress` é só do administrador).
- `K6_WEB_DASHBOARD=true`: abre um **painel ao vivo** em http://localhost:5665.
- `K6_WEB_DASHBOARD_EXPORT`: salva o relatório final com os gráficos em `relatorio-k6.html`.

Parâmetros opcionais (variáveis de ambiente):

| Variável | Padrão | O que faz |
| :--- | :--- | :--- |
| `VUS` | 12 | Usuários virtuais gerando carga de CPU |
| `RAMP` | 1m | Tempo de subida da carga |
| `HOLD` | 6m | Tempo com a carga máxima |
| `DOWN` | 30s | Tempo de descida |
| `STRESS_MS` | 4000 | Duração de cada requisição `/stress` (máx. 30000) |

Dois cenários rodam juntos: **carga_cpu** (chama `/stress`, que ocupa as vCPUs do container do backend) e
**navegacao** (3 torcedores consultando a vitrine). Os limites (*thresholds*) exigem que a vitrine
continue respondendo durante a carga: menos de 5% de falhas e p95 abaixo de 3 s.

> A stack tem um único container de backend. O teste mostra quanto ele aguenta, e o resultado depende da
> máquina onde o Docker roda. Em computadores modestos os limites podem falhar, e isso é esperado.

## O que acompanhar durante o teste

1. O painel do k6 (http://localhost:5665) com as requisições e a latência.
2. O consumo de CPU do container: `docker stats` (linha do `backend`).
3. No painel admin (`/admin` → Infraestrutura): o estado dos serviços e os servidores que responderam.
4. Ao final, o `relatorio-k6.html` com os gráficos do teste completo.
