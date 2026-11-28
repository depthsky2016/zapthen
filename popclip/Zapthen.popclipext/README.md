# Zapthen 的 PopClip 扩展（过渡用，0.2.0 起不再是主入口）

只放一个「下一步」按钮：把选中文字、来源 App 的 bundle id、浏览器地址交给 Zapthen（`zapthen://select?text=&app=&url=`），Zapthen 在鼠标旁弹出排好序的下一步。

安装：双击 `Zapthen.popclipext` 文件夹（PopClip 会弹确认框）。需要先把 Zapthen 装进 /Applications 并运行一次。

**不要和 Zapthen 自带的选中小条同时开。** 0.2.0 起 Zapthen 自己监听选中、自己弹小条（默认开）；PopClip 也开着，选中后会同时出现两条小条。二选一：

1. 退出 PopClip，只用 Zapthen 小条（想替掉 PopClip 就这样）。
2. 两个都留，按 App 分工：在 PopClip 设置里把某些 App 加进它的忽略列表，同时在 Zapthen 设置 →「不弹小条的 App」里加上其余不想让 Zapthen 弹的 App。
3. 只想用 PopClip：Zapthen 菜单栏里取消「选中后自动弹出小条」（⌃⌥N 快捷键仍可用）。

Zapthen 菜单栏检测到 PopClip 在运行时，会在图标旁显示 ⚠︎，菜单顶部有一行提示「PopClip 也在运行，两者会同时弹」。
