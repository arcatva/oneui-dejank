# One UI Dejank

[English](README.md) | **中文**

针对三星 One UI（骁龙机型）动画卡顿的修复。
一个 Root 模块加一个 App，每项修复都有独立开关。

| 开关 | 作用 | 实测¹ |
|---|---|---|
| **渲染路径** | | |
| 实时调度 | 系统界面和桌面的主线程与渲染线程，以及 system_server 的三个动画线程，以 `SCHED_FIFO` 1 运行。同时关闭 Google 的 `sys.use_fifo_ui`：它会在应用离开前台时立即把应用降回普通线程。 | system_server 动画线程等待 CPU：每段 trace 538–900 → 12–51 ms |
| 跳过合成提频 | 将 `vendor.display.enable_perf_hint_large_comp_cycle` 设为 0。仅在性能服务的配置本就忽略该请求时提供。 | 显示服务等待性能服务：每 9 秒 178 ms、最长 73 ms → 0 |
| **常驻内存** | | |
| 系统界面、桌面、system_server | 每个进程单独放进一个内存组，设 `memory.swap.max=0`：堆内存不会被换出，文件页照常回收。system_server 默认关闭。 | |
| **内存分配** | | |
| 显存 | Adreno 驱动拿不到大块内存时直接改用小块，不再先回收内存。 | 等待大块内存：每 7 秒 1400–2700 次 → 约 30 次 |
| 内核 | 可以回退到 `vmalloc` 的内核请求不再先为连续内存做回收，与 Linux 6.16 的行为一致。默认关闭。 | |

¹ 一台 Galaxy Z Fold8（SM-F971B，内核 6.12 android16），Perfetto trace。

## 要求

- 已 Root，并有模块管理器：KernelSU、Magisk 或 APatch。
- 骁龙机型，系统为 One UI。目前只在上面这台手机上运行过。
- 显存和内核两项修复针对 GKI 内核系列 `android12-5.10` 到 `android16-6.12` 构建，只有 `android16-6.12` 在真机上运行过。

设备不支持的修复会说明原因，不做任何改动。

## 安装

1. 从 [Releases](https://github.com/arcatva/oneui-dejank/releases) 下载 zip，在 Root 管理器中刷入，App 会一并安装。
2. 打开 **Dejank**，授予 Root，点 **应用**。

部分设置只在 Android 或显示服务启动时读取，此时 App 会显示 **待重启** 并提供软重启。如果 Root 在开机之后才生效，跳过合成提频每次开机需要软重启一次。

## 撤销

关闭对应开关，或停用模块后重启。不会写入 `/system` 或 `/vendor`。

如果应用修复的过程中手机意外关机，下次开机不会应用任何修复，直到你点 **恢复**。

## 问题是怎么找到的

复现卡顿时抓取 Perfetto trace（调度、内存回收、binder、块设备 I/O），对每一个迟到的帧追问：绘制这一帧的线程当时在等什么？

**等 CPU。** 负载高时，温控把核心限制在约 1.6 GHz，同时有 40 到 70 个线程在排队等 CPU。Android 自带的开关只让前台应用的线程成为实时线程；系统界面在其他应用上方绘制、桌面在打开应用时播放动画，以及 system_server 的动画线程，都和其他线程一起排队。

**等性能服务。** GPU 参与合成的帧，高通显示服务会先向性能服务请求提频，并等到回复才继续合成。负责回复的线程是普通优先级，负载高时这一帧就得等它，有一次等了 73 ms。而手机的 `perfboostsconfig.xml` 已为这颗芯片停用了该请求（`0x1097`），在 73 ms 和 50 ms 那两次调用期间，CPU 最低频率一直是 883 MHz。关掉这个请求没有任何损失。

**等一大块内存。** 内存分配中的等待全部落在 Adreno 驱动内存池的档位上（32 KB 到 1 MB），没有单页，几乎都发生在 SurfaceFlinger、系统界面和桌面上。设备树里的 `qcom,mempool-retry-min-order` 让驱动在改用小块之前先回收内存再重试。[`kgsl_nowait`](kmod/kgsl_nowait.c) 只把这一个数值设为 0，卸载时恢复原值，不修改任何代码。

## 尚未解决

- 手机发热：温控会限制 CPU，帧能用到的 CPU 随之减少。
- 后台保留大量应用时，应用需要自己回收内存。

## 构建

全部由 CI 构建：[`build.yml`](.github/workflows/build.yml)。

```sh
bash tests/run.sh dash          # 在模拟的手机上测试模块脚本
./gradlew :app:assembleRelease  # App
```

内核模块为每个 GKI 内核系列各构建一份，见 `kmod` 任务。

## 许可证

[GPL-2.0](LICENSE)
