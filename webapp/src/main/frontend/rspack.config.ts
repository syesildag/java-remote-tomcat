import path from 'node:path';
import { defineConfig } from '@rspack/cli';
import { ReactRefreshRspackPlugin } from '@rspack/plugin-react-refresh';

// Must match <finalName> in webapp/pom.xml: the context path Tomcat serves the app under.
const CONTEXT = '/java-remote-tomcat';
// Where the page loads the bundle from (HelloServlet writes <script src="app/main.js">, relative to /<context>/world).
const APP_PATH = `${CONTEXT}/app/`;
const TOMCAT = process.env.TOMCAT_URL ?? 'http://localhost:8080';

// Production (`rspack build`, run by Maven): one minified bundle, app/main.js, written under webapp/target so
// `mvn clean` removes it; the WAR plugin copies target/frontend into the WAR root.
//
// Development (`npm run dev` = `rspack serve --mode development`): a dev server on :3000 in front of a running
// Tomcat. It serves app/* from memory with hot module replacement + React Fast Refresh, and proxies every other
// /<context>/ path (the HTML shell from HelloServlet, api/greeting) to Tomcat. Open
// http://localhost:3000/java-remote-tomcat/world: the real page and API, with instant frontend updates.
export default defineConfig((_env, argv) => {
  const dev = argv.mode === 'development';
  return {
    mode: dev ? 'development' : 'production',
    entry: { main: './src/main.tsx' },
    output: {
      path: path.resolve(import.meta.dirname, '../../../target/frontend/app'),
      filename: '[name].js',
      // Hot-update chunks are fetched from here, so it must be where the dev server serves app/.
      publicPath: dev ? APP_PATH : 'auto',
      clean: !dev,
    },
    resolve: { extensions: ['...', '.ts', '.tsx'] },
    module: {
      rules: [
        {
          test: /\.tsx?$/,
          exclude: /node_modules/,
          loader: 'builtin:swc-loader',
          options: {
            detectSyntax: 'auto',
            jsc: { transform: { react: { runtime: 'automatic', development: dev, refresh: dev } } },
          },
        },
      ],
    },
    // The HMR plugin itself is added by the dev server (devServer.hot); Fast Refresh needs its own plugin.
    plugins: dev ? [new ReactRefreshRspackPlugin()] : [],
    // React + MUI is ~440 kB minified, above the 244 kB default hint; one page, so no warning noise.
    performance: { hints: false },
    devServer: {
      port: 3000,
      hot: true,
      static: false,
      devMiddleware: { publicPath: APP_PATH },
      proxy: [
        {
          // Everything of the app except the bundle itself goes to Tomcat; the HMR websocket (/ws) stays here.
          pathFilter: (pathname: string) => pathname.startsWith(CONTEXT) && !pathname.startsWith(APP_PATH),
          target: TOMCAT,
        },
      ],
    },
  };
});
