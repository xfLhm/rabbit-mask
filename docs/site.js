(() => {
  "use strict";

  const promptElement = document.getElementById("install-prompt");
  const statusElement = document.getElementById("copy-status");
  const promptPanel = document.getElementById("prompt-panel");
  const buttons = Array.from(document.querySelectorAll("[data-copy-prompt]"));

  if (!promptElement || !statusElement || buttons.length === 0) {
    return;
  }

  const promptText = promptElement.textContent.replace(/\u00a0/g, " ").trim();
  const timers = new Map();

  function announce(message) {
    statusElement.textContent = message;
  }

  function setButtonState(button, state) {
    const label = button.querySelector("[data-copy-label]");
    if (!label) {
      return;
    }

    if (!button.dataset.defaultLabel) {
      button.dataset.defaultLabel = label.textContent;
    }

    const restored = state === "default";
    label.textContent = restored ? button.dataset.defaultLabel : state;
    button.classList.toggle("is-copied", state === "已复制，粘贴给 AI");
  }

  function restoreLater(button, delay) {
    window.clearTimeout(timers.get(button));
    const timer = window.setTimeout(() => {
      setButtonState(button, "default");
      timers.delete(button);
    }, delay);
    timers.set(button, timer);
  }

  function selectPrompt() {
    const selection = window.getSelection();
    if (!selection) {
      return;
    }

    const range = document.createRange();
    range.selectNodeContents(promptElement);
    selection.removeAllRanges();
    selection.addRange(range);
    promptElement.focus({ preventScroll: true });
  }

  async function copyText() {
    if (navigator.clipboard && window.isSecureContext) {
      try {
        await navigator.clipboard.writeText(promptText);
        return true;
      } catch (error) {
        // Fall through to selecting the text for a manual copy.
      }
    }

    selectPrompt();
    try {
      return document.execCommand("copy");
    } catch (error) {
      return false;
    }
  }

  async function handleCopy(button) {
    window.clearTimeout(timers.get(button));

    const copied = await copyText();
    if (copied) {
      if (promptPanel) {
        promptPanel.classList.remove("is-selection");
      }
      setButtonState(button, "已复制，粘贴给 AI");
      announce("安装提示词已复制，可以粘贴给 AI。");
      restoreLater(button, 3200);
      return;
    }

    selectPrompt();
    if (promptPanel) {
      promptPanel.classList.add("is-selection");
    }
    setButtonState(button, "已选中，请手动复制");
    announce("自动复制失败，已选中安装提示词。请按 Command-C 复制。");
    promptElement.scrollIntoView({
      behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
      block: "center",
    });
    restoreLater(button, 5200);
  }

  buttons.forEach((button) => {
    setButtonState(button, "default");
    button.addEventListener("click", () => {
      void handleCopy(button);
    });
  });
})();
