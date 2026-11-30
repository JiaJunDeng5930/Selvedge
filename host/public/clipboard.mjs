export async function copyText(text) {
  if (navigator.clipboard?.writeText) {
    try {
      await navigator.clipboard.writeText(text);
      return;
    } catch {
      // DEFENSE: Browser clipboard permissions can reject a direct write after a button click.
    }
  }
  // DEFENSE: The async Clipboard API is absent on the VPN's HTTP origin.
  const active = document.activeElement;
  const field = document.createElement('textarea');
  field.value = text;
  field.readOnly = true;
  field.style.cssText = 'position:fixed;inset:0;inline-size:1px;block-size:1px;opacity:0;pointer-events:none';
  (active?.closest('dialog:modal') ?? document.body).append(field);
  try {
    field.focus({ preventScroll: true });
    field.select();
    if (!document.execCommand('copy')) throw new Error('Clipboard write rejected');
  } finally {
    field.remove();
    active?.focus({ preventScroll: true });
  }
}
