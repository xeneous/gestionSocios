-- Deshace archivar_cc_pre2024.sql: devuelve los movimientos y quita las aperturas.
BEGIN;

DELETE FROM public.cuentas_corrientes WHERE tipo_comprobante IN ('SAP', 'SAC');
DELETE FROM public.tipos_comprobante_socios WHERE comprobante IN ('SAP', 'SAC');

INSERT INTO public.cuentas_corrientes SELECT * FROM public.cuentas_corrientes_pre2024;
INSERT INTO public.detalle_cuentas_corrientes SELECT * FROM public.detalle_cuentas_corrientes_pre2024;

DROP TABLE public.detalle_cuentas_corrientes_pre2024;
DROP TABLE public.cuentas_corrientes_pre2024;

COMMIT;
