import React from 'react';
import { createRoot } from 'react-dom/client';
import './styles/app.css';
import './styles/tokens.css';
import { initSentryRenderer } from './sentry';
import { App } from './App';

function boot(mocked = false) {
  // The mock has no Electron IPC for Sentry to talk to.
  if (!mocked) initSentryRenderer();

  // Pre-apply dark theme before first paint so CSS vars resolve immediately.
  document.documentElement.dataset.theme = 'dark';

  const root = createRoot(document.getElementById('app')!);
  root.render(<App />);
}

// Plain-browser dev (no preload): stand in a mock API so the panel renders.
if (import.meta.env.DEV && !window.clippy) {
  void import('./dev/mockClippy').then(() => boot(true));
} else {
  boot();
}
