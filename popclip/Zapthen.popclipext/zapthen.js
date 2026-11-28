// Zapthen 的 PopClip 触发器：只放一个「下一步」按钮。
// 契约（PopClip 官方文档 /dev/js-modules、popclip.d.ts）：
//   input.text = 选中文字；context.appIdentifier = 来源 App 的 bundle id；context.browserUrl = 浏览器当前页地址（没有则空串）
//   popclip.openUrl(url, {activate:false}) 打开 zapthen:// 链接，不把 Zapthen 切到前台。
// 受 URL 长度限制，选中文字超过 6000 字符时截断（App 端另有 20000 字上限）。
const enc = encodeURIComponent;

defineExtension({
  actions: [
    {
      title: "下一步",
      icon: null,
      requirements: ["text"],
      code: (input, options, context) => {
        const text = input.text.length > 6000 ? input.text.slice(0, 6000) : input.text;
        const url =
          "zapthen://select?text=" + enc(text) +
          "&app=" + enc(context.appIdentifier || "") +
          "&url=" + enc(context.browserUrl || "");
        popclip.openUrl(url, { activate: false });
      },
    },
  ],
});
