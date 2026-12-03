import { defineConfig, loadEnv } from 'vite';
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { resolve } from 'node:path';
import { Principal } from '@icp-sdk/core/principal';
export default defineConfig(({ command, mode }) => {
  const visualTest = process.env.LOOKOUT_VISUAL_TEST === '1';
  if (visualTest && command !== 'serve') throw new Error('Visual test identity cannot be included in production builds');
  const testConfig = visualTest ? JSON.parse(readFileSync('work/visual-env.json', 'utf8')) : null;
  const settings = loadEnv(mode, process.cwd(), 'LOOKOUT_');
  const discovery = settings.LOOKOUT_DISCOVERY_OPT_IN === '1';
  const customDomain = settings.LOOKOUT_CUSTOM_DOMAIN;
  if (customDomain && !/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{1,62}$/.test(customDomain)) {
    throw new Error('LOOKOUT_CUSTOM_DOMAIN must be a hostname without a scheme or path');
  }
  const config = command === 'build' && (discovery || customDomain)
    ? {
        frontend: Principal.fromText(settings.LOOKOUT_DISCOVERY_FRONTEND_ID || '').toText(),
        backend: Principal.fromText(settings.LOOKOUT_DISCOVERY_BACKEND_ID || '').toText(),
      }
    : null;
  if (config && (config.frontend === '2vxsx-fae' || config.backend === '2vxsx-fae' || config.frontend === config.backend)) {
    throw new Error('Two distinct canister principals required');
  }
  const customOrigin = config && customDomain ? `https://${customDomain}` : '';
  const derivationOrigin = config ? `https://${config.frontend}.icp0.io` : '';
  return {
    define: {
      'import.meta.env.LOOKOUT_CUSTOM_ORIGIN': JSON.stringify(customOrigin),
      'import.meta.env.LOOKOUT_DERIVATION_ORIGIN': JSON.stringify(customOrigin ? derivationOrigin : ''),
      'import.meta.env.LOOKOUT_CUSTOM_BACKEND_ID': JSON.stringify(customOrigin ? config.backend : ''),
    },
    resolve: visualTest ? { alias: { '@icp-sdk/auth/client': resolve('work/visual-auth.js') } } : {},
    plugins: [...(config ? [{ name: 'lookout-public-assets', generateBundle() {
      if (discovery) {
        this.emitFile({ type: 'asset', fileName: '.well-known/ic-architecture', source: JSON.stringify({
          version: '1.0.0', canisters: [{ id: config.frontend, name: 'frontend', role: 'the frontend' }, { id: config.backend, name: 'backend', role: 'the backend' }],
        }, null, 2) + '\n' });
        this.emitFile({ type: 'asset', fileName: '.well-known/ii-derivation-origin', source: derivationOrigin + '\n' });
      }
      if (customOrigin) {
        this.emitFile({ type: 'asset', fileName: '.well-known/ic-domains', source: customDomain + '\n' });
        this.emitFile({
          type: 'asset', fileName: '.well-known/ii-alternative-origins',
          source: JSON.stringify({ alternativeOrigins: [customOrigin] }) + '\n',
        });
      }
    }}] : []), ...(visualTest ? [{ name: 'local-visual-test', configureServer(server) {
      server.middlewares.use((_request, response, next) => {
        response.setHeader('Set-Cookie', `ic_env=${encodeURIComponent(`ic_root_key=${testConfig.rootKey}&PUBLIC_CANISTER_ID:backend=${testConfig.backend}`)}; Path=/; SameSite=Lax`);
        next();
      });
    } }] : [])],
    server: { host: '127.0.0.1', port: 5197, strictPort: true, proxy: { '/api': 'http://127.0.0.1:8197' } },
  };
});
