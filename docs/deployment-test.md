# 部署验收记录

2026-12-15（香港时间） · 刘铠睿 · [部署说明](deployment.md)

## 范围与结论

Windows Docker Desktop 4.89.0，Linux Engine 29.7.2，宿主 Compose v5.5.0。课程仓库基于 `develop` 的 `0379470906440c02b57f31f831f8f2c7a7b53b77`。原版 Agent 报 `docker: unknown command: docker compose`。检查 `docker:29-cli` 后从其插件目录复制 Compose，重建为 Python 3.12.13、Compose v5.8.1 的 Linux Agent，用户为 jenkins，状态目录权限 0700。

本机另建临时 Git 仓库和 Jenkins 多分支任务 `acceptance`，使用相同的 Jenkinsfile、Controller 和 Agent 构建配置。只在实验环境改用本地 Git 源、端口 15126 与项目 `vc-lab-app-1215`。各测试提交仅存在于临时仓库，`ci-test-failure` 导入原分支历史。课程仓库的 `main` 仍为 `93a9afd`，尚无应用流水线。**正式 GitHub 触发、合并后的 main 与小组演示主机仍待组长安排联调。**

## Jenkins 实测

| 任务 | 版本 | 实际结果 |
| --- | --- | --- |
| main #1 | e12f7ad | 3 项通过，首次上线。HTTP 200，计数 1 |
| ci-test-failure #1 | 5934970 | 1 失败、2 通过，跳过 Build image。应用 ID 仍为 3bb32d99b45e，计数 2 |
| develop #1 | e12f7ad | 3 项通过并构建，按分支条件跳过 Deploy，容器未换，计数 3 |
| main #2 | d9cd455 | 修复前发现同一 SHA 重建后旧镜像不可用，拒绝变更，退出 2。旧版仍健康，计数 4 |
| main #3 | bae1a6e | 修复并重新建立基线后，页面由原版变为 v2，计数 5 → 6，当前与上一版记录正确 |
| main #4 | a823ed0 | 临时使用失败分支断言，1 失败、2 通过。Build image 和 Deploy 均跳过，计数 7 |
| main #5 | 8952539 | 临时 Dockerfile 复制不存在的文件，3 项测试通过、构建失败，跳过部署，计数 8 |
| main #6 | 077af3e | Docker Hub 获取 Python 镜像元数据时 EOF，跳过部署，计数 9。该次未执行健康故障测试 |
| main #7 | 077af3e | 重跑同一提交，3 项通过并构建。候选不健康，自动恢复 bae1a6e，HTTP 200，计数 10。脚本退出 1，流水线 FAILURE |
| main #8 | e7e5f3e | 重启隔离 Jenkins 后用修正的脚本接续发布。3 项测试通过，上一成功版本为 bae1a6e，HTTP 200，计数 10 → 11，流水线 SUCCESS |

#3 到 #6 的应用容器为 `1fa4a37314a7`，`GET /healthz` 均返回 200。#2 拒绝升级后，实验人员先备份测试状态文件，使用同一 SHA 的新镜像强制重建测试应用，再经健康检查重新登记。修复后脚本为每个成功镜像保留同 SHA 的独立本地标签。下表的故障测试另行验证了这个分支。

### 关键日志摘录

main #4 的测试拦截与 main #7 的恢复结果如下。恢复后的应用容器为 `9ac58a9a3a39`。从 #1 到 #7，Redis 容器一直为 `f488a71359d9`，换版与回滚均未重建它。

```text
Stage "Build image" skipped due to earlier failure(s)
Stage "Deploy" skipped due to earlier failure(s)
```

```text
container vc-lab-app-1215-app-1 is unhealthy
Observed visit-counter:bae1a6e6f59d5a205f96ce8584e41ba1d28a0171 sha256:7572c26541c70add326ba3043834a108bf9c1db724cb69efd77fb130982f163c running healthy
2026-12-15T04:29:04Z candidate=visit-counter:077af3e6bb1b6ae82279f97002e482e4113b93af current=visit-counter:bae1a6e6f59d5a205f96ce8584e41ba1d28a0171 previous=visit-counter:e12f7adb1c4c187dbba1a867096259d624dc5a9e result=failed target=visit-counter:bae1a6e6f59d5a205f96ce8584e41ba1d28a0171 rollback=success
ERROR: script returned exit code 1
Finished: FAILURE
```

## Docker 与异常测试

| 场景 | 实际观察 |
| --- | --- |
| 原始项目 | `vc-baseline-1215` 端口 15125，原始 Compose 两服务健康，`/healthz` 为 200，首页 1 → 2，卷 `vc-baseline-1215_redis-data` |
| SHA 首次部署 | `vc-direct-1215` 运行 0379470，镜像 ID 前缀 f09a179d844b，running healthy |
| 更新、故障与手动恢复 | `vc-test-1797308665-11966` 计数 1 → 2。测试把升级标签改指其他 ID，再启动只休眠的候选，等待 15 秒超时。成功恢复保留的 f0150b9f082e，退出 1，计数 3。异常检查后为 4，重新部署初始版本后为 5 |
| 缺参、候选不存在、并发 | 分别退出 2。并发测试先持有项目锁再尝试部署 |
| 记录异常 | 另设空状态目录、缺失回滚镜像、记录与运行容器不一致，均拒绝替换并退出 2 |
| 首发失败 | `vc-edge-1215` 检出 unhealthy，停止失败应用，`rollback=unavailable`，退出 1。随后健康版本上线成功 |
| 回滚失败 | 把候选和恢复的等待上限都设为 1 秒，均超时，`rollback=failed`，退出 3。恢复默认等待时间重试成功 |
| Redis 持久化 | `vc-direct-1215` 的 `CONFIG GET appendonly` 返回 yes。保留卷强制重建 Redis 后健康接口 200，首页计数 1 → 2 |
| 状态持久化 | 多次 Jenkins `deleteDir()` 后仍可读。另起一个全新 Agent 容器只读挂载同一命名卷，`versions`、`history.log` 的 SHA-256 分别与原 Agent 一致 |

### 复查与回归测试

- **版本文件异常**。复查时把 `versions` 建成目录，旧脚本将临时文件移入目录并误报成功。修正后在同一项目 `vc-review-1215` 重试，脚本先拒绝部署，退出 2。异常多行记录和失效符号链接也分别退出 2。
- **自动恢复**。`vc-test-1797309193-28938` 完整执行 `scripts/test-deploy.sh`，包含上述目录和多行记录测试。故障版本超时后恢复到保留镜像，记录 `rollback=success`，脚本按预期返回 1。访问计数从 1 连续增到 5，测试最终通过。
- **手动恢复**。修正部署文档中的 Bash 正则运算符后，直接提取文档命令，在 `vc-doc-review-1215` 验证 0379470 → bae1a6e → 0379470。三次健康检查均返回 200，计数 1 → 2 → 3。旧版页面恢复，Redis 容器 ID 未变，当前与上一版本记录正确交换。

### 在独立环境复跑

在具备 Docker socket 权限且能运行 Git、Bash、flock、Compose 的 Linux 环境进入仓库根目录。选择已构建的健康 SHA 镜像，以下示例假设本机已有当前提交的镜像。运行前确认 15555 端口空闲。脚本按时间和随机数建立项目，测试镜像标签取自临时测试名的 Git 对象哈希，不代表正式提交。测试结束会停止项目，保留容器、镜像、数据卷和记录。若中途失败，按开头输出的项目名检查日志和停止该测试项目。

```bash
image="visit-counter:$(git rev-parse HEAD)"
docker image inspect "$image" >/dev/null
DEPLOY_STATE_DIR="$HOME/.local/state/visit-counter-tests" TEST_PORT=15555 bash scripts/test-deploy.sh "$image"
```

脚本覆盖部署、升级、标签变化、超时恢复、记录异常、手动恢复和计数。首发失败与恢复超时在另一个测试项目单独执行。复现 Jenkins 需在独立 Git 源中保留 `main` 判断，依次更新页面、单独引入失败断言、在 Dockerfile 复制不存在的文件、改为只休眠的启动命令，每次恢复前一项故障，分别扫描并保存控制台结果。

## 论文对比

手动组在 `vc-baseline-1215` 用指定镜像执行 Compose，先部署 0379470，再切换到只休眠的测试镜像。等待 15 秒超时后，操作者指定原始 `visit-counter:local` 重跑 Compose，接口恢复 200，计数从 3 继续到 4。流水线组使用隔离 Jenkins 的手动扫描。两组都使用 Compose 自带的健康检查，本次只比较操作和故障路径，未进行性能测量。

| 维度 | 手动部署 | Jenkins 流水线 |
| --- | --- | --- |
| 人工操作 | 选择镜像，调用 Compose，检查容器，访问健康接口和首页 | 发起分支扫描，在控制台和页面核对结果 |
| 版本定位 | 手动比对 APP_IMAGE 与 docker inspect | 自动用完整提交 SHA 构建，脚本核对运行镜像 ID |
| 健康检查 | 人工指定等待上限并判断返回值 | 脚本等待健康状态，验证标签、ID 和容器状态 |
| 失败处理 | 人工选择已知可用镜像，重新启动并复查 | 测试或构建失败不部署，候选不健康则恢复并复查，保留失败状态 |
| 记录 | 本次依据终端输出整理 | Jenkins 控制台及独立卷上的成功版本和部署历史 |
