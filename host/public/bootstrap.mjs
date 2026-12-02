const surface = document.getElementById('surface');
const startup = document.getElementById('selvedge-startup');
const content = startup.querySelector('.startup-content');

function offerReload(title, detail, failed) {
  const heading = document.createElement('h1');
  heading.textContent = title;
  const message = document.createElement('p');
  message.setAttribute('role', failed ? 'alert' : 'status');
  message.textContent = detail;
  const reload = document.createElement('button');
  reload.type = 'button';
  reload.textContent = '重新加载';
  reload.addEventListener('click', () => window.location.reload());
  content.replaceChildren(heading, message, reload);
  if (!startup.isConnected) surface.replaceChildren(startup);
  surface.inert = false;
}

// DEFENSE: A stalled module load or first measurement leaves the static
// startup view in place. Offer a way to recover if it has not been replaced.
const deadline = setTimeout(() => {
  if (startup.isConnected) offerReload('页面资源仍在加载',
    '可以继续等待。若长时间没有变化，请重新加载页面。', false);
}, 12_000);

// DEFENSE: A rejected module can fail before the extracted program can render recovery.
import('./app.mjs').catch(error => {
  clearTimeout(deadline);
  console.error(error);
  offerReload('页面资源加载失败', '请检查网络连接，然后重新加载页面。', true);
});
