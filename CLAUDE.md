# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Обзор проекта

Docker-based ephemeral GitHub Actions self-hosted runners для развёртывания на удалённом VPS. Каждый runner работает в контейнере, выполняет один job и перезапускается с чистым состоянием.

## Архитектура

- **setup-runner.sh** — основной скрипт развёртывания. Подключается по SSH к VPS, устанавливает Docker при необходимости, собирает образ, разворачивает per-repo конфигурации. Ожидает вызов из `scripts/setup-runner.sh`, файлы образа — из `runner/` (см. пути `$SCRIPT_DIR/runner/*` в скрипте).
- **Dockerfile** — образ на базе `ghcr.io/actions/actions-runner:latest` с Docker CLI внутри.
- **entrypoint.sh** — при старте контейнера: получает registration token через GitHub API (из PAT), конфигурирует runner как ephemeral, при SIGTERM/SIGINT — deregister через remove-token.
- **docker-compose.yml** — два сервиса: `runner` (масштабируется через `--scale`) и `cleanup` (ежедневный `docker system prune`). Переменные берутся из `.env`.

## Структура на VPS

```
/opt/github-runners/
  Dockerfile, entrypoint.sh    # общий образ (один на все репо)
  owner-repo/                  # per-repo директория
    docker-compose.yml
    .env                       # REPO, ACCESS_TOKEN, RUNNER_PREFIX, LABELS
```

## Команды

```bash
# Развернуть runners на VPS
./scripts/setup-runner.sh --host user@host --token ghp_xxx --repo owner/repo

# Удалить runners
./scripts/setup-runner.sh --host user@host --repo owner/repo --remove
```

Тестов и линтеров в проекте нет — это набор shell-скриптов и Docker-конфигурации.

## Важные детали

- PAT должен быть classic (`ghp_` или `github_pat_` префикс) с scope `repo`. Registration tokens (`ghr_`) не подходят для ephemeral runners.
- Docker socket монтируется в контейнер — runners могут запускать Docker (service containers в workflows).
- `.env` файлы создаются с `chmod 600` для безопасности токенов.
- Runner name генерируется как `{hostname}-{repo-slug}-{uuid8}` для уникальности при scale.
