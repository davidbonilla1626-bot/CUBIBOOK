const url = 'https://qtdicovhuemoecwudfqx.supabase.co';
const key = 'sb_publishable_EjTYWZDZTYVqreFzXK-58w_U0-tOi2f';

async function verifyFase2() {
  console.log('--- VERIFICANDO ESTADO DE FASE 2 EN SUPABASE ---');
  let allPassed = true;

  // 1. Verificar Tablas nuevas
  const tables = ['buildings', 'floors', 'resources', 'cubicle_resources', 'schedules', 'activity_logs', '_backup_cubiculos_fase1'];
  for (const t of tables) {
    const res = await fetch(`${url}/rest/v1/${t}?limit=1`, {
      headers: { 'apikey': key, 'Authorization': `Bearer ${key}` }
    });
    if (res.ok) {
      console.log(`✅ Tabla '${t}': DISPONIBLE (HTTP ${res.status})`);
    } else {
      console.log(`❌ Tabla '${t}': NO DISPONIBLE (HTTP ${res.status})`);
      allPassed = false;
    }
  }

  // 2. Verificar cubiculos preservados y enriquecidos
  const cubRes = await fetch(`${url}/rest/v1/cubiculos?select=id,nombre,codigo,area,estado,capacidad&limit=5`, {
    headers: { 'apikey': key, 'Authorization': `Bearer ${key}` }
  });
  if (cubRes.ok) {
    const cubData = await cubRes.json();
    console.log(`✅ Cubículos encontrados: ${cubData.length}`);
    cubData.forEach(c => console.log(`   - [${c.codigo || 'SIN CODIGO'}] ${c.nombre} | Cap: ${c.capacidad} | Estado: ${c.estado} | Área: ${c.area}`));
  } else {
    console.log('❌ Error consultando cubículos:', await cubRes.text());
    allPassed = false;
  }

  // 3. Verificar RPC validate_admin_code
  const rpcCode = await fetch(`${url}/rest/v1/rpc/validate_admin_code`, {
    method: 'POST',
    headers: { 'apikey': key, 'Authorization': `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ p_code: 'CUBIBOOK-ADMIN-2026' })
  });
  if (rpcCode.ok) {
    const valid = await rpcCode.json();
    console.log(`✅ RPC validate_admin_code con CUBIBOOK-ADMIN-2026: VÁLIDO = ${valid}`);
  } else {
    console.log(`❌ RPC validate_admin_code: HTTP ${rpcCode.status} -> ${await rpcCode.text()}`);
    allPassed = false;
  }

  // 4. Verificar RPC verify_and_assign_admin_role
  const rpcRole = await fetch(`${url}/rest/v1/rpc/verify_and_assign_admin_role`, {
    method: 'POST',
    headers: { 'apikey': key, 'Authorization': `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ p_invite_code: 'CUBIBOOK-ADMIN-2026' })
  });
  const roleText = await rpcRole.text();
  console.log(`ℹ️ RPC verify_and_assign_admin_role (sin sesión): HTTP ${rpcRole.status} -> ${roleText}`);

  console.log(allPassed ? '\n🎉 ¡FASE 2 VERIFICADA EXITOSAMENTE EN SUPABASE!' : '\n⚠️ FASE 2 AÚN NO HA SIDO APLICADA EN SUPABASE.');
  return allPassed;
}

verifyFase2();
