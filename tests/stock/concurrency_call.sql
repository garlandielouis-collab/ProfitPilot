\set ON_ERROR_STOP off
\timing on
SELECT public.confirm_store_order('b0000000-0000-0000-0000-000000000099'::UUID) AS concurrent_result;
