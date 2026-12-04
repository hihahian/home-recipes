window.addEventListener('flutter-first-frame', () => {
  document.querySelector('#loading')?.remove();
});

if ('serviceWorker' in navigator) {
  window.addEventListener('load', async () => {
    try {
      const response = await fetch('version.json', { cache: 'no-store' });
      if (!response.ok) return;
      const { version, build_number } = await response.json();
      const registration = new URL('offline.js', document.baseURI);
      registration.searchParams.set('version', `${version}.${build_number}`);
      await navigator.serviceWorker.register(registration, { updateViaCache: 'none' });
    } catch {
      // A disconnected browser can keep using its previously installed worker.
    }
  });
}
