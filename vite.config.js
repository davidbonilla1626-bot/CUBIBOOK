import { defineConfig, loadEnv } from 'vite';
import react from '@vitejs/plugin-react';

// https://vitejs.dev/config/
export default defineConfig(({ mode }) => {
  // Carga variables del archivo .env sin el prefijo VITE_ (solo en memoria del servidor Node.js)
  const env = loadEnv(mode, process.cwd(), '');
  const ADMIN_SECRET = env.ADMIN_INVITE_CODE || 'biblioteca2026';

  return {
    plugins: [
      react(),
      {
        name: 'secure-admin-auth-middleware',
        configureServer(server) {
          server.middlewares.use('/api/validate-admin-auth', (req, res, next) => {
            if (req.method !== 'POST') return next();
            let body = '';
            req.on('data', (chunk) => {
              body += chunk;
            });
            req.on('end', () => {
              try {
                const parsed = JSON.parse(body || '{}');
                const candidate = (parsed.code || '').trim();
                const isValid = candidate.toLowerCase() === ADMIN_SECRET.toLowerCase();
                res.setHeader('Content-Type', 'application/json');
                res.end(JSON.stringify({ valid: isValid }));
              } catch (e) {
                res.statusCode = 400;
                res.setHeader('Content-Type', 'application/json');
                res.end(JSON.stringify({ valid: false, error: 'Petición inválida' }));
              }
            });
          });
        },
      },
    ],
    server: {
      port: 5173,
      host: true,
    },
  };
});
