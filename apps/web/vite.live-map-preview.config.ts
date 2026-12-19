import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwind from '@tailwindcss/vite';
import { resolve } from 'node:path';

// Separate no-network fixture. Never include the normal entry point, APKs or runtime API.
export default defineConfig({root:resolve('tests/b09-owner-live-preview'),envFile:false,publicDir:false,plugins:[react(),tailwind()],
  build:{outDir:resolve('dist-live-map'),emptyOutDir:true}});
