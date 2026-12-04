# 我家的菜谱

Web 和 Android 使用同一套 Flutter 应用与 Material 3 组件。先挑一道想吃的菜，按家里的口味搭配当天菜单，再打开菜谱逐步跟做。

## 本地运行

使用 Flutter 3.50.1。Android 本地构建需要 JDK 21、Android SDK 36 及 Flutter 指定的 NDK。

```sh
flutter pub get --enforce-lockfile
flutter test
flutter run -d chrome
flutter build web --release --web-content-hash --no-web-resources-cdn
flutter build apk --debug
```

Web 静态文件在 `build/web/`。用 HTTP 服务打开这个文件夹，例如 `python -m http.server 8080 --bind 127.0.0.1 --directory build/web`。首次完整载入后，浏览器可以离线打开；离线缓存需要 HTTPS 或 localhost。安卓调试包在 `build/app/outputs/flutter-apk/app-debug.apk`，使用独立的 `.debug` 应用标识，适合先试用。

Windows 下如果着色器编译器在中文路径报找不到 `runtime_effect.glsl`，可从 ASCII 路径运行项目与 Flutter SDK，例如用 `subst` 临时映射盘符。

蒸鸡蛋可以在菜谱中找到。点「开始跟做」，称重一步填 `100`，进入下一步即可看到 `150 克水`。复制成「我家做法」后，可以改加水比例、火力或计时。点「写一步」可以选准备、烹调、收尾的预设，也可以手动写或添加自己的选项。步骤右侧菜单可插入、复制、调序或存成选项。

在「设置 → 家庭成员」填写忌口和在家状态。在家的成员参与菜单提醒，自动搭配会避开命中的食材。选好菜后，「今日菜单」会显示全桌和人均营养估算。填有明确用量的常见食材可按 [USDA FoodData Central](https://fdc.nal.usda.gov/download-datasets/) 的数据计算，未计入的食材和近似换算会列出。

在「设置 → DeepSeek 菜谱导入」为这台设备配置自己的 API 密钥，再从「菜谱 → AI 导入」提交文字、图片或两者。整理原资料时，缺失用量和做法会出现在核对提示中。也可以按想法起草新做法。导入先进入编辑器，确认后保存。密钥保存在本机安全存储，菜谱资料只在提交导入时发送给 DeepSeek。

## 双端同步

在两台设备的「设置 → WebDAV 同步」填入同一个已有 HTTPS 文件夹、用户名和密码。连接测试会在该文件夹写入和清理一个临时文件。通过测试后，应用会把菜谱、收藏、口味、家庭成员、步骤选项和每日菜单同步到 `home-recipes-v1.json`。浏览器默认只在当前页面会话保留登录，安卓默认通过设备安全存储记住登录。

Web 跨域时，请把实际网页来源加入 WebDAV 服务端的 CORS 白名单，允许 `GET`、`HEAD`、`PROPFIND`、`PUT`、`DELETE` 和预检 `OPTIONS`，放行 `Authorization`、`Cache-Control`、`Content-Type`、`Depth`、`If-Match`、`If-None-Match`，并通过 `Access-Control-Expose-Headers` 暴露 `ETag`。也可部署同源 HTTPS 反向代理，保留条件请求头、`412` 响应和对应资源的强 ETag。

坚果云在 Android 上使用原生 HTTP。连接详情会显示各方法的状态码和 ETag 类型。坚果云返回无引号的版本标记时，客户端按原值测试 `If-Match`，确认旧版本写入会得到 `412` 后才使用。只有弱标记或无法验证条件请求时，保留本地改动，暂停写入。坚果云公开入口的网页预检会要求认证，网页直连可能需要同源代理。

两端各自保存改动。相同记录的并发修改会在「同步冲突」里出现另一份版本，处理前两个版本都有保留。

## GitHub 构建和更新

把项目放入选定的 GitHub 仓库。Android 直接检查**公开可下载**的 Release。仓库的网页部署是可选项，需先选定可见性并开启 GitHub Pages。

1. 在仓库 Actions Secrets 设置 `ANDROID_KEYSTORE_BASE64`、`ANDROID_STORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`。保管并在后续发版使用同一把发行签名密钥。
2. 如果要部署到 Pages，把发布来源设为 GitHub Actions，再设置仓库变量 `DEPLOY_GITHUB_PAGES=true`。每次推送到 `main` 后会自动部署。默认按仓库名生成路径，自定义域名根路径时可设置 `WEB_BASE_HREF=/`。
3. 修改 `pubspec.yaml` 的 `version`，每次增加 `+` 后的构建号，并推送与版本一致的标记，如 `v0.2.0` 对应 `0.2.0+2`。工作流检查代码并生成 Web 包。具备签名配置且标记尚未发布时，工作流生成签名 APK 并发布 Release。

正式 Android 版本启动时检查 Release。安装需要设备打开系统安装界面并确认。Web 发布后刷新即可进入新版；正在跟做的页面不会被强制刷新。
