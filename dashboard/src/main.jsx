import React from 'react'
import { createRoot } from 'react-dom/client'
import App from './App'
import './styles.css'

createRoot(document.getElementById('root')).render(
  <React.StrictMode>
    <App />
  </React.StrictMode>
)

// Service Worker nur im Produktions-Build und nur in Secure Contexts
// (HTTPS oder localhost). Im LAN-HTTP läuft das Dashboard ohne SW weiter.
if (import.meta.env.PROD && 'serviceWorker' in navigator) {
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('/sw.js').catch(() => {
      /* Offline-Shell ist optional; das Dashboard bleibt online voll nutzbar. */
    })
  })
}
