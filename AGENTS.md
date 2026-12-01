# 给 AI 助手的说明

本仓库是**公开**的开源项目。

## 安全
- 不要提交密码、Token、私钥、服务器地址、端口、站点域名、邮箱或任何个人信息。站点相关的设置保存在服务器的 `/opt/nodemail/.deploy/site-profile.json`，不进入仓库。
- 提交作者使用 GitHub 隐私邮箱（`<id>+<用户名>@users.noreply.github.com`），不要用真实邮箱。

## 修改流程
- 只在 GitHub 上修改：新建分支、提交、开 PR。PR 会自动运行 `Verify application`（类型检查、离线测试、构建、`npm audit`），通过后由仓库所有者确认合并。
- 不要直接修改服务器上的文件，下次部署会被覆盖。

## 部署
- 合并到 main 后，`Deploy owner website` 会自动测试、构建镜像，并部署到作者的站点，通常 5 分钟左右。
- 部署使用 Secrets 里的部署专用钥匙 `DEPLOY_SSH_KEY`。服务器把它锁定在 `scripts/deploy-gate.sh`，只能执行 `part`、`assemble`、`deploy`、`status` 四个请求（分块上传镜像、拼接校验、后台部署、查询进度）。不需要、也不要索取服务器登录钥匙。
- `scripts/deploy.sh`、`deploy_preflight.py`、`snapshot_rollback.py`、`cleanup_releases.py`、`site_profile.py`、`deploy-gate.sh` 的改动不会自动生效，服务器运行的是预先安装的副本（见 `release-tools/README.md`）。改了这些文件，要在 PR 里说明，由所有者重新安装。

## 发布新版本
1. 用 PR 把 `package.json` 和 `package-lock.json` 里的版本号改成新版本，合并并部署。
2. 在 GitHub 上发布 Release，标签为 `v<版本号>`，用中文写"更新内容"和"验证"。发布后文档站会自动更新，管理后台的"版本更新"会显示这份说明。
