import { copyText } from './clipboard.mjs';

const command = document.querySelector('code');
const copy = document.getElementById('copy-command');
const result = document.getElementById('copy-result');
copy.hidden = false;
copy.addEventListener('click', async () => {
  try {
    await copyText(command.textContent);
    result.textContent = '已复制。粘贴后请替换 SSH 地址或主机别名。';
  } catch {
    // DEFENSE: A browser can decline clipboard writes on an HTTP origin.
    const text = document.createRange();
    text.selectNodeContents(command);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(text);
    result.textContent = '已选中命令。请使用浏览器的复制操作。';
  }
});
