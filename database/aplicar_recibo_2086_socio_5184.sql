-- Aplica el recibo 2086 a la factura 2086 (socio 5184, 05/04/2024, $16.500).
-- Ambos quedaron sin cancelar. Si no están exactamente así, no cambia nada.
DO $$
DECLARE v_n INTEGER;
BEGIN
  UPDATE public.cuentas_corrientes
  SET cancelado = importe, updated_at = NOW()
  WHERE idtransaccion IN (620925447, 620925448)
    AND socio_id = 5184
    AND documento_numero = '2086'
    AND btrim(tipo_comprobante) IN ('FC', 'COB')
    AND importe = 16500
    AND COALESCE(cancelado, 0) = 0;
  GET DIAGNOSTICS v_n = ROW_COUNT;

  IF v_n <> 2 THEN
    RAISE EXCEPTION 'Se esperaban 2 movimientos y hay %. No se grabó nada.', v_n;
  END IF;
END $$;
