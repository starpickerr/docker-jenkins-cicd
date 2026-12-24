# 部署与回滚

刘铠睿 · 自动部署模块 · [实测记录与论文对比](deployment-test.md)

## 第一次接入

1. 在 Docker 主机运行 `docker compose ls -a`、`docker volume ls` 和 `docker ps -a`。正式演示默认使用项目 `visit-counter`、端口 `127.0.0.1:5000` 和卷 `visit-counter_redis-data`。本地直接运行 Compose 通常用目录名作为项目名，先核对历史卷。若要沿用旧环境，在 Agent 的 `environment` 下设置 `DEPLOY_PROJECT` 为旧项目名、`APP_PORT` 为原端口，保持不变。切换项目名会看到另一份计数。不要删除旧卷。
2. 按 [Jenkins 初始化说明](../jenkins/README.md) 准备 `jenkins/.env`。在仓库根目录运行下列 PowerShell 命令，重建 Agent 以安装 Compose 并挂载状态卷。仅在受信任的本地环境运行，Agent 能通过 Docker socket 管理整台 Docker 主机。
3. 首次部署前，若已有运行中的应用且没有记录，脚本只接受与该容器标签和 ID 一致的候选版本。旧环境使用 `:local` 时，需先确认卷、项目名和备份，再由负责人在约定窗口停止旧应用并首次发布 SHA 镜像。首次发布没有历史回滚点。

```powershell
docker compose --env-file jenkins/.env -f jenkins/compose.yaml up -d --build
docker compose --env-file jenkins/.env -f jenkins/compose.yaml exec -T agent docker compose version
docker compose --env-file jenkins/.env -f jenkins/compose.yaml exec -T agent test -w /var/lib/visit-counter-deploy
```

Jenkins 多分支任务使用 `docker-linux`。检出后运行 pytest，成功才构建 `visit-counter:<40 位提交 SHA>`，只有分支名精确等于 `main` 才执行 `bash scripts/deploy.sh "$IMAGE_REF"`。正式发布时以合并后实际检出的提交为准。`ci-test-failure` 的旧流水线包含检出、测试和构建，尚无部署阶段，不能单独证明 `main` 上的部署拦截。

## 上线与故障处理

- 脚本要求 Linux、Bash、flock、能连接同一引擎的 Docker CLI 及支持 `up --wait --wait-timeout` 的 Compose。默认每次等待最多 60 秒，可用 `DEPLOY_TIMEOUT` 调整。Jenkins 整条流水线仍受 30 分钟上限约束。
- 脚本按项目加锁，核对本地镜像、运行容器、已有版本和 Redis 卷。先启动或复用 Redis，不重建它。再用 `--no-build --pull never --no-deps --force-recreate` 只替换 app。首次可能需拉取 Redis。单实例替换期间会短暂中断。
- Compose 从 app 内请求 `/healthz`。脚本再核对镜像引用、镜像 ID、运行状态和健康状态。成功后用同目录临时文件原子替换 `versions`。若该路径是目录、符号链接或文件内容异常，脚本在替换应用前拒绝部署。同一 SHA 重新部署不挤掉上一个不同版本。
- 每个成功镜像额外保留本地标签 `visit-counter-rollback/<项目名>:<同一 SHA>`，不上传。相同提交再次构建可能改变镜像 ID。原标签失效时只用 ID 匹配的保留镜像恢复。保留标签会占用本机镜像存储，演示期间不要清理它们。
- 候选失败，恢复本次开始前的成功版本并再次检查。`versions` 保存最后一次成功结果，回滚失败时实际状态可能不同。请先查容器和日志。外部强制中止或 Docker 主机断电也需人工核对。

| 退出码 | 行为 |
| --- | --- |
| 0 | 上线成功 |
| 1 | 候选失败，已恢复或首次无版本可恢复。后者尝试停止失败应用。结合日志区分其他命令错误 |
| 2 | 参数、锁或前置核对不通过。不要直接覆盖状态文件 |
| 3 | 恢复未通过检查，立即检查镜像、端口、Redis 和容器日志 |

## 核对版本与答辩

在 Jenkins 打开构建的 Console Output，复制 `Built visit-counter:...`。在 Docker 主机的仓库根目录执行以下 PowerShell 命令。若沿用旧项目，替换项目名和端口。

```powershell
$project = 'visit-counter'
$cid = docker compose -p $project ps -q app
docker inspect -f '{{.Config.Image}} {{.Image}} {{.State.Health.Status}}' $cid
curl.exe -i http://127.0.0.1:5000/healthz
curl.exe -s http://127.0.0.1:5000/ | Select-String 'data-testid'
$dir = "/var/lib/visit-counter-deploy/$project"
docker compose --env-file jenkins/.env -f jenkins/compose.yaml exec -T agent cat "$dir/versions"
docker compose --env-file jenkins/.env -f jenkins/compose.yaml exec -T agent tail -n 8 "$dir/history.log"
```

`versions` 依次为当前成功镜像、镜像 ID、上一成功镜像。`-` 表示没有上一个版本。`history.log` 按 UTC 追加候选、成功版本、结果、恢复目标和恢复结果。状态根目录可用 `DEPLOY_STATE_DIR` 指定。所有部署应共用同一状态卷和项目名，Jenkins 的 `deleteDir()` 只清理工作区。

演示时依次展示健康升级后的页面和 SHA、测试失败后的跳过记录及未变的容器 ID、不健康候选的失败日志与恢复版本。每次只访问一次首页并记下计数。健康探针不增加计数。不要为演示在正式分支注入故障。

## 手动恢复上一成功版本

在同一 Agent、含本次部署脚本和 Compose 文件的可信工作目录运行下列 Bash 命令。先暂停其他发布。若 Jenkins 清过工作区，可从本机将 `scripts/` 和根 `compose.yaml` 复制到 Agent 的临时目录。确认上一个 SHA 标签仍与保留镜像一致后再部署。手动恢复属于一次新发布，成功后新旧记录交换。

```bash
set -eu
project=${DEPLOY_PROJECT:-visit-counter}
dir=${DEPLOY_STATE_DIR:-/var/lib/visit-counter-deploy}/$project
read -r current id previous < "$dir/versions"
[[ $previous =~ ^visit-counter:[0-9a-f]{40}$ ]] || exit 2
saved=$(docker image inspect -f '{{.Id}}' "visit-counter-rollback/$project:${previous#*:}")
actual=$(docker image inspect -f '{{.Id}}' "$previous")
[[ $actual == "$saved" ]] || { echo '上一个标签已改变，请人工核对'; exit 2; }
bash scripts/deploy.sh "$previous"
```

若状态缺失、镜像不符或回滚失败，先用 `docker compose -p visit-counter ps -a` 和 `docker compose -p visit-counter logs --tail 50 app redis` 核对，再比对历史记录、容器 ID 和保留镜像。缺镜像时先找回经过验证的版本，缺卷时先检查项目名和备份。不要把未知容器登记为成功，也不要删除 Redis 卷。
