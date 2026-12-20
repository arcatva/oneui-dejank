## v1.0.0

- Render path: the threads that draw System UI's, the home app's and system_server's animations run as real-time threads, in place of Google's `sys.use_fifo_ui`.
- Render path: Skip composition boost. Qualcomm's display service no longer waits for the perf service on frames the GPU composes, where the perf configuration ignores that request anyway.
- Kept in RAM: one rule for every process, the heap is never swapped out; a switch each for System UI, the home app and system_server.
- Memory allocation: GPU memory, and Kernel (off by default).
- Removed: the raised `vm.watermark_scale_factor` and the shader compiler kept in RAM. No trace showed either to help; updating undoes both.
- The app is redesigned and follows the system language (English, Chinese).

- 渲染路径：系统界面、桌面和 system_server 绘制动画的线程以实时优先级运行，取代 Google 的 `sys.use_fifo_ui`。
- 渲染路径：跳过合成提频。GPU 参与合成的帧，高通显示服务不再等待性能服务；仅在性能配置本就忽略该请求时生效。
- 常驻内存：所有进程统一规则，堆内存不被换出；系统界面、桌面、system_server 各有一个开关。
- 内存分配：显存，以及内核（默认关闭）。
- 移除：调高的 `vm.watermark_scale_factor` 和常驻内存的着色器编译器。没有 trace 显示两者有效，更新后自动撤销。
- App 重新设计，跟随系统语言（英文、中文）。

## v0.1.1

- No-wait GPU memory is built for every GKI kernel series, `android12-5.10` to `android16-6.12`. Only `android16-6.12` has run on a phone.
- A phone whose driver never waits shows "Not needed" instead of "No build".
- Removing the module removes the app.
- Signed with a temporary key: the next update replaces the app and asks for root again.

- 显卡修复覆盖全部 GKI 内核系列（`android12-5.10` 到 `android16-6.12`），只有 `android16-6.12` 在真机上跑过。
- 驱动本来就不等待的手机显示"Not needed"，不再显示"No build"。
- 卸载模块时一并卸载 App。
- 本版使用临时密钥签名：下次更新会替换 App，需要重新授予 Root。

## v0.1.0

First release: No-wait GPU memory, More free memory, Keep the UI in RAM.

首个版本：显卡内存不等待、更多空闲内存、界面常驻内存。
