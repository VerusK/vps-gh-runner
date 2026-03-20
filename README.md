# GitHub Self-Hosted Runners (Docker)

Скрипт для развёртывания GitHub Actions self-hosted runners на удалённом VPS. Каждый runner работает в Docker-контейнере, ephemeral (чистое состояние после каждого job'а).

## Требования

- VPS с Ubuntu (22.04+), SSH-доступ
- GitHub PAT (classic) с scope `repo` — [создать тут](https://github.com/settings/tokens)
- Docker устанавливается автоматически если отсутствует

## Быстрый старт

```bash
./scripts/setup-runner.sh \
  --host user@1.2.3.4 \
  --token ghp_xxxxxxxxxxxx \
  --repo owner/repo-name
```

Runner появится в: `https://github.com/owner/repo-name/settings/actions/runners`

## Использование

```
./scripts/setup-runner.sh [OPTIONS]

Required:
  --host USER@HOST      SSH-адрес VPS (например root@1.2.3.4)
  --token TOKEN         GitHub PAT (classic с scope repo)
  --repo OWNER/REPO     GitHub-репозиторий (например myorg/myproject)

Optional:
  --runners N           Количество runner-инстансов (по умолчанию: 2)
  --labels LABELS       Лейблы через запятую (по умолчанию: self-hosted,linux,x64)
  --remove              Остановить и удалить runners с VPS
```

## Несколько репозиториев

Один VPS может обслуживать несколько репо. Каждый репо получает свою директорию:

```bash
# Репо 1
./scripts/setup-runner.sh --host user@1.2.3.4 --token ghp_xxx --repo org/frontend

# Репо 2
./scripts/setup-runner.sh --host user@1.2.3.4 --token ghp_xxx --repo org/backend --runners 4

# Репо 3
./scripts/setup-runner.sh --host user@1.2.3.4 --token ghp_xxx --repo org/mobile --labels self-hosted,linux,arm64
```

Структура на VPS:
```
/opt/github-runners/
  Dockerfile            # общий образ (билдится один раз)
  entrypoint.sh
  org-frontend/         # per-repo контейнеры
    docker-compose.yml
    .env
  org-backend/
    docker-compose.yml
    .env
```

## Удаление runners

```bash
# Удалить runners конкретного репо с VPS
./scripts/setup-runner.sh --host user@1.2.3.4 --repo org/frontend --remove
```

Offline-runners могут остаться в GitHub UI. Удалить вручную:
- GitHub → repo → Settings → Actions → Runners → ••• → Remove

Или через API:
```bash
# Список runners
curl -s -H "Authorization: token ghp_xxx" \
  https://api.github.com/repos/OWNER/REPO/actions/runners | jq '.runners[] | {id, name, status}'

# Удалить по ID
curl -s -X DELETE -H "Authorization: token ghp_xxx" \
  https://api.github.com/repos/OWNER/REPO/actions/runners/ID
```

## Использование в workflow

В `.github/workflows/*.yml` замени:

```yaml
# было
runs-on: ubuntu-latest

# стало
runs-on: self-hosted
```

## Управление

```bash
# Статус контейнеров
ssh user@1.2.3.4 'cd /opt/github-runners/owner-repo && sudo docker compose ps'

# Логи runner'а
ssh user@1.2.3.4 'cd /opt/github-runners/owner-repo && sudo docker compose logs -f runner'

# Перезапуск
ssh user@1.2.3.4 'cd /opt/github-runners/owner-repo && sudo docker compose restart runner'

# Масштабирование (добавить runners)
ssh user@1.2.3.4 'cd /opt/github-runners/owner-repo && sudo docker compose up -d --scale runner=4'
```

## Как это работает

- **Образ**: официальный `ghcr.io/actions/actions-runner` + Docker CLI
- **Ephemeral**: каждый runner выполняет один job и перезапускается с чистым состоянием
- **Токен**: PAT используется для автоматической регистрации при каждом запуске контейнера
- **Docker socket**: монтируется для поддержки service containers (postgres, redis и т.д.)
- **Cleanup**: sidecar-контейнер ежедневно запускает `docker system prune` для очистки диска

## Безопасность

- PAT хранится в `.env` с правами `600` (только владелец)
- Runners ephemeral — нет накопления состояния между job'ами
- Docker socket даёт доступ к Docker daemon хоста — используйте только на выделенном runner VPS
