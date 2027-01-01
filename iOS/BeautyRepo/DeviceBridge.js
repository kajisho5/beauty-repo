// Installed at document start in the local application document only.
(() => {
  "use strict";
  const bridge = window.webkit?.messageHandlers?.deviceActions;
  if (!bridge || window !== window.top || location.protocol !== "file:") return;
  const send = (action, body) => bridge.postMessage({ action, ...body });
  const namePattern =
    /^BeautyRepo(?:-[A-Za-z0-9-]+)?\.(png|mp4|webm|ics|beautyrepo)$/;
  const limits = { png: 20, mp4: 256, webm: 256, ics: 1, beautyrepo: 512 };
  const calendar = "data:text/calendar;charset=utf-8,";
  let busy = false;

  function valid(file, name) {
    const type = namePattern.exec(name)?.[1];
    return (
      type &&
      file instanceof Blob &&
      file.size > 0 &&
      file.size <= limits[type] * 1048576
    );
  }
  function requireTap() {
    if (navigator.userActivation?.isActive === false) {
      throw new DOMException("タップして操作してください。", "NotAllowedError");
    }
  }
  function notice(message, persistent = false) {
    const box = document.createElement("div");
    box.role = "status";
    box.textContent = message;
    box.style.cssText =
      "position:fixed;left:50%;top:18px;transform:translateX(-50%);width:max-content;" +
      "max-width:90%;padding:10px 16px;background:#442e3c;color:white;font-size:14px;" +
      "border-radius:15px;z-index:2147483647;pointer-events:none;text-align:center";
    document.body.append(box);
    if (!persistent) setTimeout(() => box.remove(), 4500);
    return box;
  }

  // Blob URLs produced in a file-origin WKWebView cannot always be fetched.
  // Track only live handles, releasing them together with the owning component.
  const objects = new Map();
  Object.defineProperty(window, "__beautyBlob", { value: (url) => objects.get(url) });
  const create = URL.createObjectURL.bind(URL);
  const revoke = URL.revokeObjectURL.bind(URL);
  URL.createObjectURL = (value) => {
    const url = create(value);
    if (value instanceof Blob) objects.set(url, value);
    return url;
  };
  URL.revokeObjectURL = (url) => {
    objects.delete(url);
    revoke(url);
  };

  async function share(file, name) {
    requireTap();
    if (busy) throw new Error("共有が終わるまでお待ちください。");
    if (!valid(file, name)) {
      throw new Error(
        "ファイルの形式かサイズを確認してください。バックアップの上限は512 MBです。",
      );
    }
    busy = true;
    let id, progress;
    try {
      id = await send("start", { name, size: file.size });
      // No unbounded readAsDataURL or base64 string for videos or notebooks.
      const chunkSize = 384 * 1024;
      if (file.size > 4194304) progress = notice("共有の準備中…", true);
      for (let offset = 0; offset < file.size; offset += chunkSize) {
        const bytes = new Uint8Array(
          await file.slice(offset, offset + chunkSize).arrayBuffer(),
        );
        let raw = "";
        for (let i = 0; i < bytes.length; i += 8192) {
          raw += String.fromCharCode(...bytes.subarray(i, i + 8192));
        }
        await send("append", { id, offset, chunk: btoa(raw) });
        if (progress)
          progress.textContent =
            "共有の準備中… " +
            Math.floor((100 * (offset + bytes.length)) / file.size) +
            "%";
      }
      progress?.remove();
      const done = await send("share", { id });
      id = null;
      if (!done)
        throw new DOMException("共有をキャンセルしました。", "AbortError");
    } finally {
      if (id) await send("abort", { id }).catch(() => {});
      progress?.remove();
      busy = false;
    }
  }

  document.addEventListener(
    "click",
    async (event) => {
      const link = event.target.closest?.("a[download]");
      if (!link) return;
      event.preventDefault();
      if (!event.isTrusted) return;
      try {
        const url = link.getAttribute("href") || "";
        const file =
          url.startsWith(calendar) && link.download === "BeautyRepo.ics"
            ? new Blob([decodeURIComponent(url.slice(calendar.length))], {
                type: "text/calendar",
              })
            : objects.get(url);
        await share(file, link.download);
      } catch (error) {
        if (error.name !== "AbortError") {
          notice(
            error.message?.includes("512 MB")
              ? error.message
              : "共有できませんでした。空き容量を確認し、もう一度お試しください。",
          );
        }
      }
    },
    true,
  );

  // WKWebView availability of the Web Share and Clipboard APIs varies by OS.
  // Keep built-in implementations when they already support this operation.
  if (!navigator.canShare || !navigator.share) {
    const canShare = (payload) =>
      Boolean(
        payload?.files?.length === 1 &&
        valid(payload.files[0], payload.files[0]?.name),
      );
    try {
      Object.defineProperties(navigator, {
        canShare: { value: canShare, configurable: true },
        share: {
          configurable: true,
          value: async (payload) => {
            if (!canShare(payload))
              throw new TypeError("共有できない形式です。");
            const [file] = payload.files;
            await share(file, file.name);
          },
        },
      });
    } catch {
      /* The download action remains available. */
    }
  }
  if (!navigator.clipboard?.writeText) {
    try {
      Object.defineProperty(navigator, "clipboard", {
        configurable: true,
        value: {
          async writeText(value) {
            requireTap();
            await send("copy", { text: String(value) });
          },
        },
      });
    } catch {
      /* Existing app controls offer manual selection. */
    }
  }
})();
