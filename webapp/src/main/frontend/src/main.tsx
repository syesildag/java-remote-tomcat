import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import CssBaseline from '@mui/material/CssBaseline';
import { ThemeProvider, createTheme } from '@mui/material/styles';
import App from './App';
import { readInitialState } from './initialState';

const theme = createTheme({ colorSchemes: { dark: true } });

// HelloServlet renders a plain-HTML greeting inside #root; React replaces it once this bundle runs, so the
// server's state is read first and the app starts from it.
const root = document.getElementById('root');
if (root) {
  const initial = readInitialState(root);
  createRoot(root).render(
    <StrictMode>
      <ThemeProvider theme={theme}>
        <CssBaseline />
        <App initial={initial} />
      </ThemeProvider>
    </StrictMode>,
  );
}
