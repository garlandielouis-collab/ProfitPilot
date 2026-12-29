CREATE OR REPLACE FUNCTION auth.uid() RETURNS UUID LANGUAGE sql AS $$
  SELECT 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid
$$;