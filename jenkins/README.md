# Jenkins 持续集成

## 在 Windows 上启动

打开 Docker Desktop，确认它使用 Linux 容器，在仓库根目录运行 `docker info`。首次启动时，将 `jenkins/.env.example` 复制成 `jenkins/.env`，填入自选的 `JENKINS_ADMIN_PASSWORD`，然后执行：

```powershell
if (-not (Test-Path jenkins/.env)) { Copy-Item jenkins/.env.example jenkins/.env }
# Edit jenkins/.env and set JENKINS_ADMIN_PASSWORD
docker compose --env-file jenkins/.env -f jenkins/compose.yaml up -d --build
docker compose --env-file jenkins/.env -f jenkins/compose.yaml logs -f controller agent
```

首次启动需要下载 Jenkins、插件和 Agent 的工具。日志出现 Jenkins 初始化完成、Agent 连接成功后，在浏览器打开 [http://localhost:8080](http://localhost:8080)，使用 `admin` 和 `jenkins/.env` 中的密码登录。如果更改了 `JENKINS_PORT`，同时更新 `JENKINS_PUBLIC_URL` 和浏览器地址。

Compose 会创建 Jenkins 管理服务和名为 `docker-linux` 的 Agent。Agent 用 WebSocket 连入 Jenkins，在 Linux 容器里运行 Git、Python 3.12 和 Docker CLI，并通过 Docker Desktop 的套接字构建镜像。这个 Agent 可以控制该 Docker 引擎，适用于团队信任的分支。其他 Linux 主机的 Docker socket 若属于非 root 组，在 `.env` 中将 `DOCKER_SOCKET_GID` 设为该组的数字 GID。

## GitHub 触发

Jenkins 启动后会创建 `visit-counter` 多分支任务，每 30 分钟自动扫描 GitHub 仓库中包含 `Jenkinsfile` 的分支。推送提交后，也可以在 `visit-counter` 项目页点击 **Scan Multibranch Pipeline Now**，手动发起扫描。

如果演示要求 GitHub 在推送时立即通知 Jenkins，先让 Jenkins 的 HTTPS 入口能接收 GitHub 请求，将 `JENKINS_PUBLIC_URL` 改为该地址，再由有仓库管理权限的成员在 GitHub 的 **Settings → Webhooks** 增加 webhook。Payload URL 填 `https://<Jenkins 域名>/github-webhook/`，Content type 选 `application/json`，事件选 **Just the push event**。用一次推送核对 GitHub 的投递记录、Jenkins 分支扫描日志和实际构建 SHA。

## 测试和镜像

```mermaid
flowchart LR
    A[GitHub 推送] --> B[Jenkins 发现提交]
    B --> C[检出源代码]
    C --> D[运行 pytest]
    D -->|失败| E[发布测试结果并结束]
    D -->|通过| F[发布测试结果并构建 SHA 镜像]
    F --> G{main 分支?}
    G -->|否| H[跳过部署]
    G -->|是| I[执行 deploy.sh 并验证健康状态和镜像 ID]
```

- 成功构建时，在 Jenkins 的 **Test Result** 查看 pytest 结果，核对控制台中的 `Built visit-counter:<完整 SHA>`，再用 `docker image inspect visit-counter:<完整 SHA>` 验证本机镜像。
- 仅 `main` 自动调用 [deploy.sh](../scripts/deploy.sh)。脚本传递 `APP_IMAGE`，复用同一个 Docker 引擎中的镜像与 Redis 卷。首次扫描前请按[部署说明](../docs/deployment.md)检查端口、项目名和部署状态卷。测试或构建失败时不会进入部署。

## 失败演示与验收记录

GitHub 上保留 `ci-test-failure` 分支用于失败演示。该分支故意把首页计数测试中的 `"1"` 改成 `"999"`。开发和部署接入从 `develop` 开始，演示分支请单独保留。

首次扫描发现 `ci-test-failure` 时，Jenkins 会自动触发构建。重跑演示时，在 `visit-counter → ci-test-failure` 点击 **Build Now**。在 **Test Result** 查看失败断言，在 **Console Output** 确认 **Build image** 被跳过。

| 本机 Jenkins 验收构建 | 提交 | 实际结果 |
| --- | --- | --- |
| `develop #3` | `3ed7969` | 3 项测试通过，生成 `visit-counter:3ed7969170ab9d197684a9a120a3ae5b8f35fd22` |
| `ci-test-failure #1` | `5934970` | 1 项失败、2 项通过，已发布测试报告，**Build image** 被跳过，构建结果为 `FAILURE` |

## 停止 Jenkins

停止 Jenkins 可运行 `docker compose --env-file jenkins/.env -f jenkins/compose.yaml stop`。Jenkins 的任务、构建历史和配置保存在 Compose 的 `jenkins-home` 卷里。
