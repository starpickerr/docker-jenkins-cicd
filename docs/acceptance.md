# 集成验收与复现

以 [README](../README.md) 的环境准备步骤为起点。复验时记录 `git rev-parse HEAD`、Compose 项目名、端口和构建号。合并前的 Git SHA 与合并后 Jenkins 检出的 SHA 可能不同。封版复测的提交、实测结果及未验证项见对应的 GitHub 合并申请。

## 从干净检出复验

在仓库根目录打开新的 PowerShell 窗口，选用未占用的端口。以下命令仅用于独立验收，使用随机项目名、镜像标签和新的 Redis 卷。不要对已有服务执行强制重建。

```powershell
$project = "vc-check-" + [guid]::NewGuid().ToString("N").Substring(0, 10)
$env:APP_PORT = "16524"
$env:APP_IMAGE = "$project" + ":local"
docker compose -p $project config --quiet
docker compose -p $project up -d --build --wait --wait-timeout 90
.\scripts\acceptance.ps1 -Project $project
docker compose -p $project ps -q
docker compose -p $project exec -T redis redis-cli GET visits
docker compose -p $project up -d --no-build --force-recreate --wait --wait-timeout 90
docker compose -p $project ps -q
docker compose -p $project exec -T redis redis-cli GET visits
.\scripts\acceptance.ps1 -Project $project
docker compose -p $project stop
```

空卷首次运行应显示 1 → 2。重建后两个容器的 ID 都应改变，首次重新访问前 Redis 的值仍为 2。再次运行脚本应显示 3 → 4。两轮均应通过 8 项检查。若有人同时打开首页，先排除额外访问再比较读数。停止服务后保留具名卷，关闭此窗口即可结束本次环境变量设置。

单元测试按 [本地单元测试](../README.md#本地单元测试) 执行。按 [独立回滚测试](../README.md#独立回滚测试) 在 Linux 环境复测部署。回归脚本仅为随机测试项目构建临时镜像，当前用错误监听端口模拟探针不可达。正式镜像始终运行 `python -m app`。核对失败记录、恢复后的镜像 ID 和计数，不能只看标签。

## 2026 年 12 月 15 日的合并前记录

首轮验收在 Windows 11、WSL 2、Docker Engine 29.10.1 和 Compose v5.8.1 上检出 [52fef6c](https://github.com/starpickerr/docker-jenkins-cicd/commit/52fef6c1e61490ac0fe65b202cbb12b06bef0254)。下表为当时的结果。

| 项目 | 观察结果 |
| --- | --- |
| 网站与 Redis | 首页 1 → 2，连续三次健康检查均为 200 和 `ok`，计数保持 2。断开 Redis 的独立容器返回 503 和 `unavailable` |
| AOF 与卷 | `appendonly=yes`，卷挂载至 `/data`。保留卷重建两个容器后读数仍为 2，再访问首页显示 3 |
| 手动分支构建 | 独立任务 `vc-premerge-1215` 的 `feature/deploy-rollback #2` 通过 3 项测试、构建 SHA 镜像并按条件跳过 Deploy |
| 失败分支 | `ci-test-failure #2` 在 `5934970` 上 1 失败、2 通过，跳过构建。该分支的旧流水线没有部署阶段 |
| 部署回归 | `vc-test-1797315709-27640` 中候选失败后恢复到保留镜像，日志为 `rollback=success`，本次部署退出 1。Redis 容器未改变，计数从 1 连续增至 5，外层测试通过 |

当时默认任务遇到 GitHub API 匿名限流，手动分支构建没有验证 Webhook。[部署组的实验记录](deployment-test.md) 使用另一个临时仓库，其中的 `main` 和故障提交只属于隔离实验。两轮结果均不能证明正式仓库已经上线。

## 正式合并后的核对清单

- 核对 GitHub 的合并结果、Jenkins 实际触发方式、构建号和检出 SHA。使用 Webhook 时另查投递记录。
- 按 [部署与回滚](deployment.md) 比较 `Built` 标签、`Observed` 镜像 ID、容器实际 ID、`versions` 和 `history.log`。首次部署没有历史回滚点。
- 确认两个容器健康，核对 `/healthz` 不计数、首页递增以及正式项目内 Redis 数据连续。不要用独立项目的读数作为正式站点基线。
- 失败拦截与回滚只在隔离项目中复测，保留原服务和数据卷，正式分支不引入故障提交。
