// Guia Viver Coometal: service worker simples (permite instalar como app; não guarda cópia dos dados)
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('fetch', () => {});
