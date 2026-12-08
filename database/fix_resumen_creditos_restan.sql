-- Resumen y búsqueda de morosos: un crédito sin aplicar del todo (recibo o
-- débito) RESTA de la deuda en lugar de sumar, y no cuenta como mes impago.
-- Generado a partir de las definiciones vigentes; mismas firmas y permisos.

BEGIN;

CREATE OR REPLACE FUNCTION "public"."obtener_resumen_cuentas_corrientes"("p_limit" integer DEFAULT NULL::integer, "p_offset" integer DEFAULT 0, "p_solo_activos" boolean DEFAULT true, "p_meses_minimo" integer DEFAULT NULL::integer, "p_meses_exacto" boolean DEFAULT false, "p_tarjeta_id" integer DEFAULT NULL::integer, "p_solo_residentes" boolean DEFAULT false) RETURNS TABLE("socio_id" integer, "apellido" character varying, "nombre" character varying, "grupo" character, "saldo" numeric, "rda_pendiente" numeric, "meses_impagos" bigint, "telefono" character varying, "email" character varying, "tarjeta_id" integer, "residente" boolean, "categoria_residente" character varying, "total_count" bigint)
    LANGUAGE "plpgsql" STABLE
    AS $$
DECLARE
    v_total_count BIGINT;
BEGIN
    -- Primero calcular los meses impagos para cada socio en una CTE
    -- y luego contar los que cumplen el filtro
    WITH socio_meses AS (
        SELECT
            s.id,
            s.apellido as s_apellido,
            s.nombre as s_nombre,
            s.grupo as s_grupo,
            s.telefono as s_telefono,
            s.email as s_email,
            s.tarjeta_id as s_tarjeta_id,
            s.residente as s_residente,
            s.categoria_residente as s_categoria_residente,
            COALESCE(SUM(t.signo * (cc.importe - COALESCE(cc.cancelado, 0))), 0) as saldo,
            COALESCE(
                SUM(
                    CASE
                        WHEN cc.tipo_comprobante = 'RDA' THEN cc.importe - COALESCE(cc.cancelado, 0)
                        ELSE 0
                    END
                ),
                0
            ) as rda_pendiente,
            COUNT(CASE WHEN t.signo > 0 AND cc.importe > COALESCE(cc.cancelado, 0) THEN 1 END) as meses_impagos
        FROM socios s
        INNER JOIN grupos_agrupados ga ON ga.codigo = s.grupo
        LEFT JOIN cuentas_corrientes cc ON cc.socio_id = s.id
        LEFT JOIN tipos_comprobante_socios t ON t.comprobante = cc.tipo_comprobante
        WHERE s.activo = TRUE
          AND (
            p_solo_activos = FALSE
            OR (p_solo_residentes = FALSE AND ga.activo = TRUE)
            OR (p_solo_residentes = TRUE AND (s.fecha_fin_residencia IS NULL OR s.fecha_fin_residencia >= CURRENT_DATE))
          )
          AND (p_tarjeta_id IS NULL OR s.tarjeta_id = p_tarjeta_id)
          AND (p_solo_residentes = FALSE OR s.residente = TRUE)
        GROUP BY s.id, s.apellido, s.nombre, s.grupo, s.telefono, s.email, s.tarjeta_id, s.residente, s.categoria_residente
    )
    SELECT COUNT(*) INTO v_total_count
    FROM socio_meses sm
    WHERE (p_meses_minimo IS NULL
           OR (p_meses_exacto = TRUE AND sm.meses_impagos = p_meses_minimo)
           OR (p_meses_exacto = FALSE AND sm.meses_impagos >= p_meses_minimo));

    RETURN QUERY
    WITH socio_meses AS (
        SELECT
            s.id,
            s.apellido as s_apellido,
            s.nombre as s_nombre,
            s.grupo as s_grupo,
            s.telefono as s_telefono,
            s.email as s_email,
            s.tarjeta_id as s_tarjeta_id,
            s.residente as s_residente,
            s.categoria_residente as s_categoria_residente,
            COALESCE(SUM(t.signo * (cc.importe - COALESCE(cc.cancelado, 0))), 0) as saldo,
            COALESCE(
                SUM(
                    CASE
                        WHEN cc.tipo_comprobante = 'RDA' THEN cc.importe - COALESCE(cc.cancelado, 0)
                        ELSE 0
                    END
                ),
                0
            ) as rda_pendiente,
            COUNT(CASE WHEN t.signo > 0 AND cc.importe > COALESCE(cc.cancelado, 0) THEN 1 END) as meses_impagos
        FROM socios s
        INNER JOIN grupos_agrupados ga ON ga.codigo = s.grupo
        LEFT JOIN cuentas_corrientes cc ON cc.socio_id = s.id
        LEFT JOIN tipos_comprobante_socios t ON t.comprobante = cc.tipo_comprobante
        WHERE s.activo = TRUE
          AND (
            p_solo_activos = FALSE
            OR (p_solo_residentes = FALSE AND ga.activo = TRUE)
            OR (p_solo_residentes = TRUE AND (s.fecha_fin_residencia IS NULL OR s.fecha_fin_residencia >= CURRENT_DATE))
          )
          AND (p_tarjeta_id IS NULL OR s.tarjeta_id = p_tarjeta_id)
          AND (p_solo_residentes = FALSE OR s.residente = TRUE)
        GROUP BY s.id, s.apellido, s.nombre, s.grupo, s.telefono, s.email, s.tarjeta_id, s.residente, s.categoria_residente
    )
    SELECT
        sm.id::INTEGER as socio_id,
        sm.s_apellido::VARCHAR(50) as apellido,
        sm.s_nombre::VARCHAR(50) as nombre,
        sm.s_grupo::CHAR(1) as grupo,
        sm.saldo::NUMERIC as saldo,
        sm.rda_pendiente::NUMERIC as rda_pendiente,
        sm.meses_impagos::BIGINT as meses_impagos,
        sm.s_telefono::VARCHAR(50) as telefono,
        sm.s_email::VARCHAR(100) as email,
        sm.s_tarjeta_id::INTEGER as tarjeta_id,
        sm.s_residente::BOOLEAN as residente,
        sm.s_categoria_residente::VARCHAR(50) as categoria_residente,
        v_total_count as total_count
    FROM socio_meses sm
    WHERE (p_meses_minimo IS NULL
           OR (p_meses_exacto = TRUE AND sm.meses_impagos = p_meses_minimo)
           OR (p_meses_exacto = FALSE AND sm.meses_impagos >= p_meses_minimo))
    ORDER BY sm.s_apellido, sm.s_nombre
    LIMIT p_limit
    OFFSET p_offset;
END;
$$;

CREATE OR REPLACE FUNCTION "public"."buscar_socios_con_deuda"("p_meses_impagos" integer, "p_solo_debito_automatico" boolean DEFAULT false, "p_tarjeta_id" integer DEFAULT NULL::integer, "p_meses_o_mas" boolean DEFAULT true, "p_limit" integer DEFAULT NULL::integer, "p_offset" integer DEFAULT 0) RETURNS TABLE("socio_id" integer, "apellido" character varying, "nombre" character varying, "meses_mora" bigint, "importe_total" numeric, "email" character varying, "adherido_debito" boolean, "tarjeta_id" integer, "detalles" "jsonb", "total_count" bigint)
    LANGUAGE "plpgsql" STABLE
    AS $$
DECLARE
    v_total_count BIGINT;
BEGIN
    -- Obtener el total de registros que cumplen los criterios
    WITH deudas_count AS (
        SELECT COUNT(DISTINCT cc.socio_id) as cnt
        FROM cuentas_corrientes cc
        INNER JOIN socios s ON s.id = cc.socio_id
        LEFT JOIN tipos_comprobante_socios t ON t.comprobante = cc.tipo_comprobante
        WHERE
            (cc.importe - cc.cancelado) > 0
            AND (NOT p_solo_debito_automatico OR s.adherido_debito = TRUE)
            AND (p_tarjeta_id IS NULL OR s.tarjeta_id = p_tarjeta_id)
        GROUP BY cc.socio_id
        HAVING
            CASE
                WHEN p_meses_o_mas THEN COUNT(*) FILTER (WHERE t.signo > 0) >= p_meses_impagos
                ELSE COUNT(*) FILTER (WHERE t.signo > 0) = p_meses_impagos
            END
    )
    SELECT COALESCE(SUM(cnt), 0) INTO v_total_count FROM deudas_count;

    RETURN QUERY
    WITH deudas_por_socio AS (
        -- Agrupar las deudas por socio
        SELECT
            cc.socio_id,
            s.apellido,
            s.nombre,
            s.email,
            s.adherido_debito,
            s.tarjeta_id,
            COUNT(*) FILTER (WHERE t.signo > 0) as meses_adeudados,
            SUM(t.signo * (cc.importe - cc.cancelado)) as total_adeudado,
            -- Crear array JSON con los detalles de cada deuda
            JSONB_AGG(
                JSONB_BUILD_OBJECT(
                    'documento_numero', cc.documento_numero,
                    'importe', cc.importe - cc.cancelado,
                    'vencimiento', cc.vencimiento
                )
                ORDER BY cc.documento_numero
            ) FILTER (WHERE t.signo > 0) as detalles_json
        FROM cuentas_corrientes cc
        INNER JOIN socios s ON s.id = cc.socio_id
        LEFT JOIN tipos_comprobante_socios t ON t.comprobante = cc.tipo_comprobante
        WHERE
            -- Solo registros con saldo pendiente
            (cc.importe - cc.cancelado) > 0
            -- Filtro de débito automático
            AND (NOT p_solo_debito_automatico OR s.adherido_debito = TRUE)
            -- Filtro de tarjeta
            AND (p_tarjeta_id IS NULL OR s.tarjeta_id = p_tarjeta_id)
        GROUP BY
            cc.socio_id,
            s.apellido,
            s.nombre,
            s.email,
            s.adherido_debito,
            s.tarjeta_id
        HAVING
            -- Aplicar filtro de meses según el flag p_meses_o_mas
            CASE
                WHEN p_meses_o_mas THEN COUNT(*) FILTER (WHERE t.signo > 0) >= p_meses_impagos
                ELSE COUNT(*) FILTER (WHERE t.signo > 0) = p_meses_impagos
            END
    )
    SELECT
        dps.socio_id::INTEGER,
        dps.apellido,
        dps.nombre,
        dps.meses_adeudados,
        dps.total_adeudado,
        dps.email,
        dps.adherido_debito,
        dps.tarjeta_id::INTEGER,
        dps.detalles_json as detalles,
        v_total_count as total_count
    FROM deudas_por_socio dps
    ORDER BY dps.meses_adeudados DESC, dps.apellido, dps.nombre
    LIMIT p_limit
    OFFSET p_offset;
END;
$$;

COMMIT;
