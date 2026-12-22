import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// Build-only configuration: production serves the generated dist/ through
// dashboard/server.py (no Vite dev server in the container).
export default defineConfig({
  plugins: [react()],
  server: {
    proxy: { '/api': 'http://127.0.0.1:18081' },
  },
  build: {
    outDir: 'dist',
    assetsDir: 'assets',
    sourcemap: false,
    target: 'es2019',
  },
})
