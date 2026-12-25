# Docker 与 Jenkins 实践：访问计数网站与自动部署

每次打开或刷新首页，Flask 都会让 Redis 将全站访问次数加一。Docker Compose 管理网站和 Redis。Jenkins 从 GitHub 检出代码，运行测试并构建镜像，只有通过前面阶段的 `main` 分支才进入部署阶段。

[启动网站](#安装与使用网站) · [运行单元测试](#本地单元测试) · [配置 Jenkins](#jenkins-安装与使用) · [复验回滚](#独立回滚测试) · [集成验收](docs/acceptance.md) · [项目文件](#项目文件)

```mermaid
flowchart LR
    Git[GitHub] -->|扫描或 Webhook| Controller
    Browser[浏览器] -->|HTTP| App
    subgraph Host[Docker 主机]
        Controller[Jenkins Controller] -->|分配任务| Agent[Linux Agent]
        Agent -->|测试通过后构建| Image[本地 SHA 镜像]
        Image -->|main 部署| App[Flask 容器]
        App -->|redis:6379| Redis[Redis 容器]
        Redis -->|AOF| Volume[(redis-data 卷)]
        Agent -->|版本与历史| State[(deploy-state 卷)]
    end
```

## 运行环境

使用 Docker 启动网站只需 Git 和 Docker 环境。Python、Flask 和 Redis 由容器提供。下表中的实测版本供复现时参考。

| 用途 | 环境与依赖 |
| --- | --- |
| 获取源码 | Git，实测为 Git for Windows 2.52.0 |
| 运行容器 | 实测为 Windows 11、WSL 2、Docker Desktop 4.102.0、Docker Engine 29.10.1、Compose v5.8.1。使用 Linux 容器，Compose 需支持 `up --wait` 和 `--wait-timeout` |
| 网站 | 应用镜像基于 `python:3.12-slim`，依赖见 [requirements.txt](requirements.txt)。Redis 镜像为 `redis:7.4-alpine` |
| 本地单元测试 | Python、pip 和 venv。实测为 Python 3.13.4、pytest 9.2.0、fakeredis 2.41.0，依赖见 [requirements-dev.txt](requirements-dev.txt) |
| Jenkins | Controller 和 Agent 均由 Compose 启动。Agent 使用 Python 3.12、Git、Docker CLI 和 Compose，通过 Docker 套接字连接主机引擎 |

Windows 上安装 Git 和 Docker Desktop，启用 WSL 2 后端，启动 Docker Desktop。首次构建需联网获取镜像、Python 依赖和 Jenkins 插件。以下命令默认在 PowerShell 中执行。

```powershell
git --version
docker version
docker compose version
```

确认 `docker version` 同时显示 Client 和 Server。网站默认使用本机端口 `5000`，Jenkins 使用 `8080`。Redis 仅在 Compose 网络中提供服务，无需开放主机端口 `6379`。

## 安装与使用网站

### 获取项目并启动

以下命令用于合并后从 `main` 复现。**合并前审核 PR 时，将第一行的 `--branch main` 换成 `--branch release/final-integration`。** 已有完整源码包时，进入包含 `compose.yaml` 的仓库根目录，从第三行开始执行。

```powershell
git clone --branch main https://github.com/starpickerr/docker-jenkins-cicd.git
cd docker-jenkins-cicd
docker compose up -d --build --wait --wait-timeout 90
docker compose ps
```

后续命令均在仓库根目录执行。等待 `app` 和 `redis` 均显示 `healthy`。若端口 5000 已占用，先在当前 PowerShell 窗口执行 `$env:APP_PORT = '5001'`，再运行启动命令，并改用端口 5001 访问。

### 验证访问计数

1. 打开[首页](http://127.0.0.1:5000/)，记下数字并刷新一次。无人同时访问时，数字应恰好增加 1。
2. 打开[健康检查](http://127.0.0.1:5000/healthz)。Flask 向 Redis 发送 `PING`，正常时返回 HTTP 200 和 `ok`，连接异常时返回 HTTP 503 和 `unavailable`。
3. 执行 `docker compose exec -T redis redis-cli GET visits`。读数应与刷新后的页面一致，说明健康检查没有增加访问次数。

也可以在 PowerShell 运行 `.\scripts\acceptance.ps1`。若启动时指定了 `-p my-project`，请运行 `.\scripts\acceptance.ps1 -Project my-project`。脚本读取实际映射端口，检查容器、AOF、卷、HTTP 和 Redis 读数。它会访问两次首页，**总计数增加 2**，运行时请暂停其他访问。成功时输出 `All 8 checks passed`。

### 验证数据持久化

Flask 通过 `redis:6379` 执行 `INCR visits`。Redis 开启 AOF，将写入记录保存到挂载在 `/data` 的具名卷。以下操作会短暂中断本地网站，期间请暂停访问首页。

```powershell
docker compose ps -q
docker compose exec -T redis redis-cli GET visits
docker compose up -d --no-build --force-recreate --wait --wait-timeout 90
docker compose ps -q
docker compose exec -T redis redis-cli GET visits
```

重建后，两个容器的 ID 应改变，`visits` 应保持不变。再次打开首页，计数从原值继续增加。保持 Compose 项目名不变才能复用同一个卷。`docker compose down` 默认保留具名卷，**加上 `-v` 会删除卷及其中的计数**。

## 本地单元测试

[测试用例](tests/)使用模拟 Redis，可以独立运行。在 Windows PowerShell 中直接调用虚拟环境中的解释器。

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.\.venv\Scripts\python.exe -m pytest -v
```

Linux 或 macOS 下使用 Bash。

```bash
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements-dev.txt
.venv/bin/python -m pytest -v
```

预期显示 `3 passed`，分别验证首页计数递增、健康检查不计数、Redis 不可用时健康检查返回 503。

单独运行 Flask 时需另备可连接的 Redis。默认地址为 `redis://localhost:6379/0`，可通过环境变量 `REDIS_URL` 修改。确保端口 5000 空闲，在已完成上述安装的 Windows 环境中运行 `.\.venv\Scripts\python.exe -m app`，在 Bash 中运行 `.venv/bin/python -m app`。

## Jenkins 安装与使用

### 首次配置

1. 如果 `jenkins/.env` 已存在，保留原文件。首次配置且文件不存在时，执行 `Copy-Item jenkins/.env.example jenkins/.env` 复制[配置模板](jenkins/.env.example)。
2. 编辑本地 `jenkins/.env`，为 `JENKINS_ADMIN_PASSWORD` 设置密码并保存。该文件已被 Git 忽略，请勿提交。
3. Agent 通过 Docker 套接字管理同一台主机的容器，只接入可信仓库和分支。若后续在同机部署且本地网站占用 5000 端口，先在本地网站项目中运行 `docker compose stop`，保留数据卷。

```powershell
docker compose --env-file jenkins/.env -f jenkins/compose.yaml up -d --build
docker compose --env-file jenkins/.env -f jenkins/compose.yaml logs -f controller agent
```

等待 Jenkins 初始化完成、Agent 连接成功。按 `Ctrl+C` 结束日志跟踪，后台服务继续运行。打开 [Jenkins](http://127.0.0.1:8080/)，使用 `admin` 和本地设置的密码登录，确认节点 `docker-linux` 在线。

首次部署前，运行以下命令检查 Agent 内的 Compose 和部署记录目录。第一条应输出 Compose 版本，第二条成功时没有输出，退出码为 0。

```powershell
docker compose --env-file jenkins/.env -f jenkins/compose.yaml exec -T agent docker compose version
docker compose --env-file jenkins/.env -f jenkins/compose.yaml exec -T agent test -w /var/lib/visit-counter-deploy
```

### 扫描分支并查看构建

1. 打开多分支任务 **visit-counter**。默认每 30 分钟扫描一次，点击 **Scan Multibranch Pipeline Now** 可立即扫描。推送后需要即时触发时，按 [GitHub 触发说明](jenkins/README.md#github-触发)配置 Webhook。
2. 进入具体分支，查看最近一次构建。需要重跑时点击 **Build Now**。打开构建编号，在 **Test Result** 查看测试，在 **Console Output** 核对提交 SHA、镜像标签和跳过的阶段。
3. 对照下表核对分支的预期结果。分支扫描成功仅表示 Jenkins 能发现分支，实际执行结果以该分支的构建记录为准。

| 分支 | 预期结果 |
| --- | --- |
| `release/final-integration` 等含完整流水线的非主分支 | 3 项测试通过，生成 `visit-counter:<40 位提交 SHA>` 镜像。因分支条件跳过 Deploy |
| 合并后的 `main` | 测试和镜像构建通过后进入 Deploy。按[部署说明](docs/deployment.md)核对实际镜像 ID、健康状态及版本记录 |
| `ci-test-failure` | 该分支已将首次访问的预期计数设为 999，实际为 1。1 项失败、2 项通过，跳过 Build image，结果为 FAILURE。该分支没有 Deploy 阶段 |

若扫描日志出现 `GitHub API rate limit exceeded`，可在额度恢复后重新扫描。若只复验非主分支，可新建独立的 **Multibranch Pipeline**，在 **Branch Sources** 选择 **Git**，填入克隆命令中的仓库地址。添加分支名称通配符过滤器，在 **Include** 中填入 `release/final-integration ci-test-failure`，脚本路径保留 `Jenkinsfile`。保存后查看分支构建。手动构建只能验证对应分支的流水线。

### 部署与版本恢复

[Jenkinsfile](Jenkinsfile) 定义检出、测试、镜像构建和部署四个阶段。测试或构建失败会跳过后续阶段。只有 `main` 构建成功才调用 [deploy.sh](scripts/deploy.sh)，使用已构建的镜像替换应用容器，复用 Redis。

部署脚本通过 `/healthz` 检查应用，并核对容器实际使用的镜像 ID。`deploy-state` 卷中的 `versions` 保存成功版本，`history.log` 保存部署记录。候选版本不健康时，脚本尝试恢复上一个成功版本。恢复成功会记录 `rollback=success`，本次发布仍记为失败。首次部署没有历史版本可恢复。

默认部署项目名为 `visit-counter`，和按目录名启动的本地网站使用不同的数据卷。上线前检查、运行镜像核对及手动恢复步骤见[部署与回滚](docs/deployment.md)。

## 独立回滚测试

使用支持 Bash、Git、`flock` 和 Docker Compose 的 Linux 环境。Windows 用户可在已启用 Docker Desktop 集成的 WSL 2 发行版中执行。进入通过 Git 克隆的仓库根目录，确认 15555 端口空闲。以下命令优先复用同一 Docker 引擎中的当前提交镜像，缺少时自动构建。

```bash
image="visit-counter:$(git rev-parse HEAD)"
docker image inspect "$image" >/dev/null 2>&1 || docker build -t "$image" .
DEPLOY_STATE_DIR="$HOME/.local/state/visit-counter-tests" TEST_PORT=15555 bash scripts/test-deploy.sh "$image"
```

脚本新建独立项目，依次验证部署、升级、错误版本恢复和计数连续性。测试期间不要刷新测试首页。模拟故障时出现 `exit=1 expected=1` 符合预期，最终应看到计数从 1 增至 5 和 `PASS`。通过后测试容器停止，卷、镜像和记录保留。详见[隔离环境部署测试记录](docs/deployment-test.md)。

## 停止服务与排查问题

| 需求 | 操作 |
| --- | --- |
| 停止本地网站 | `docker compose stop`。再次启动用 `docker compose up -d --wait` |
| 网站无法访问 | `docker compose ps -a` 查看端口和状态，`docker compose logs --tail 50 app redis` 查看日志 |
| Jenkins 端口被占用 | 在 `jenkins/.env` 中同时调整 `JENKINS_PORT` 和 `JENKINS_PUBLIC_URL`，重新运行 Jenkins 启动命令 |
| 停止 Jenkins | `docker compose --env-file jenkins/.env -f jenkins/compose.yaml stop`。部署的网站独立运行 |

## 项目文件

| 模块 | 文件及用途 |
| --- | --- |
| 应用与测试 | [app/](app/) 包含 Flask 路由和首页模板，[tests/](tests/) 包含测试用例 |
| 容器环境 | [Dockerfile](Dockerfile) 构建应用镜像，[compose.yaml](compose.yaml) 定义网络、端口、健康检查和数据卷 |
| 持续集成 | [jenkins/](jenkins/) 提供 Controller、Agent 和多分支任务配置，[Jenkins 使用说明](jenkins/README.md) 介绍初始化和触发方式 |
| 部署与回滚 | [scripts/deploy.sh](scripts/deploy.sh) 发布并恢复版本，[scripts/test-deploy.sh](scripts/test-deploy.sh) 验证隔离环境中的故障恢复 |
| 集成验收 | [scripts/acceptance.ps1](scripts/acceptance.ps1) 检查真实容器，[验收记录](docs/acceptance.md) 区分隔离实验与正式上线检查 |
