import { useEffect, useState } from 'react';
import Alert from '@mui/material/Alert';
import Button from '@mui/material/Button';
import Card from '@mui/material/Card';
import CardContent from '@mui/material/CardContent';
import Container from '@mui/material/Container';
import FormControl from '@mui/material/FormControl';
import InputLabel from '@mui/material/InputLabel';
import LinearProgress from '@mui/material/LinearProgress';
import MenuItem from '@mui/material/MenuItem';
import Select from '@mui/material/Select';
import Stack from '@mui/material/Stack';
import Typography from '@mui/material/Typography';
import { fetchGreeting, languageName, type Greeting } from './api';
import type { InitialState } from './initialState';

interface AppProps {
  /** What the server already rendered into #root: language, supported languages, greeting. */
  initial: InitialState;
}

export default function App({ initial }: AppProps) {
  const [language, setLanguage] = useState(initial.language);
  const [data, setData] = useState<Greeting | null>(null);
  const [error, setError] = useState<string | null>(null);
  // Bumped by the Retry button: re-runs the fetch below for the same language.
  const [attempt, setAttempt] = useState(0);

  // Fetch on every language change (and retry); abort the previous request so a slow answer can't overwrite a newer one.
  useEffect(() => {
    const controller = new AbortController();
    setError(null);
    fetchGreeting(language, controller.signal)
      .then((greeting) => {
        setData(greeting);
        // Keep the document and the URL in step, so a reload or a shared link shows the same language.
        document.documentElement.lang = greeting.language;
        const url = new URL(window.location.href);
        url.searchParams.set('lang', greeting.language);
        window.history.replaceState(null, '', url);
      })
      .catch((e: unknown) => {
        if (!controller.signal.aborted) {
          setError(e instanceof Error ? e.message : String(e));
        }
      });
    return () => controller.abort();
  }, [language, attempt]);

  const loading = data === null || data.language !== language;
  // Until the API answers (or if it fails), show what the server rendered rather than a placeholder.
  const greeting = data?.greeting ?? (language === initial.language ? initial.greeting : null) ?? '…';
  const languages = data?.languages ?? initial.languages;

  return (
    <Container maxWidth="sm" sx={{ py: 8 }}>
      <Card elevation={3}>
        {loading && !error ? <LinearProgress aria-label="loading" /> : null}
        <CardContent>
          <Stack spacing={3}>
            <Typography variant="h3" component="h1" data-testid="greeting">
              {greeting}
            </Typography>
            <FormControl fullWidth>
              <InputLabel id="language-label">Language</InputLabel>
              <Select
                labelId="language-label"
                label="Language"
                value={language}
                onChange={(e) => setLanguage(e.target.value)}
              >
                {languages.map((code) => (
                  <MenuItem key={code} value={code}>
                    {languageName(code)}
                  </MenuItem>
                ))}
              </Select>
            </FormControl>
            {error ? (
              <Alert
                severity="error"
                action={
                  <Button color="inherit" size="small" onClick={() => setAttempt((n) => n + 1)}>
                    Retry
                  </Button>
                }
              >
                {error}
              </Alert>
            ) : null}
            <Typography variant="body2" color="text.secondary">
              Served by {data?.serverInfo ?? '…'} · rendered with React and Material UI
            </Typography>
          </Stack>
        </CardContent>
      </Card>
    </Container>
  );
}
