import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import CssBaseline from '@mui/material/CssBaseline';
import { ThemeProvider, createTheme } from '@mui/material/styles';
import App from './App';

const theme = createTheme({ colorSchemes: { dark: true } });

// HelloServlet renders a plain-HTML greeting inside #root; React replaces it once this bundle runs.
const root = document.getElementById('root');
if (root) {
  createRoot(root).render(
    <StrictMode>
      <ThemeProvider theme={theme}>
        <CssBaseline />
        <App initialLanguage={root.dataset.lang ?? 'en'} />
      </ThemeProvider>
    </StrictMode>,
  );
}
