import React, { createContext, useContext, useState, useEffect, useMemo, useRef } from 'react';
import { supabase } from '../services/supabase';
import { validateAdminAuthorizationCode } from '../services/adminAuthService';

const AuthContext = createContext(null);

export const ROLE_MISMATCH_ADMIN_IN_STUDENT_MSG =
  'Esta cuenta pertenece al personal administrativo. Selecciona la opción "Administrador" para iniciar sesión.';
export const ROLE_MISMATCH_STUDENT_IN_ADMIN_MSG =
  'Esta cuenta pertenece a un estudiante. Selecciona la opción "Estudiante" para iniciar sesión.';
export const ROLE_UNRESOLVED_ERROR_MSG =
  'No fue posible verificar los permisos de tu cuenta. Intenta nuevamente.';

export function normalizeCanonicalRole(rawRoleValue) {
  const raw = String(rawRoleValue || '').toLowerCase().trim();
  if (raw === 'admin' || raw === 'administrador') return 'admin';
  if (raw === 'student' || raw === 'estudiante') return 'student';
  return null;
}

export function AuthProvider({ children }) {
  const [user, setUser] = useState(null);
  const [session, setSession] = useState(null);
  const [profile, setProfile] = useState(null);
  const [role, setRole] = useState(null);
  const [loading, setLoading] = useState(true);
  const verifyingLoginRef = useRef(false);

  /**
   * Consulta el rol real en la tabla 'user_roles' y el perfil en 'profiles'.
   * La única fuente confiable de permisos es la tabla en Supabase PostgreSQL.
   * Si commitState = false, retorna los datos verificados sin mutar aún el estado global
   * (evitando redirecciones prematuras durante la validación de modo en login).
   */
  const fetchUserData = async (userId, { commitState = true } = {}) => {
    if (!userId) {
      if (commitState) {
        setProfile(null);
        setRole(null);
      }
      return { profile: null, role: null, roleVerified: false };
    }

    try {
      // 1. Consultar rol real en public.user_roles
      let detectedRole = null;
      let roleVerified = false;
      const { data: roleData, error: roleError } = await supabase
        .from('user_roles')
        .select('role, rol')
        .eq('user_id', userId)
        .maybeSingle();

      if (roleError) {
        console.warn('⚠️ [AuthContext] Error consultando user_roles:', roleError.message);
      } else if (roleData) {
        const rawValue = roleData.role ?? roleData.rol ?? '';
        detectedRole = normalizeCanonicalRole(rawValue);
        roleVerified = Boolean(detectedRole);
      } else {
        // Cuenta estudiantil recién creada sin fila explícita aún -> rol canónico student
        detectedRole = 'student';
        roleVerified = true;
      }

      // 2. Consultar perfil en public.profiles
      let profileData = null;
      const { data: pData, error: profileError } = await supabase
        .from('profiles')
        .select('*')
        .eq('id', userId)
        .maybeSingle();

      if (profileError) {
        console.warn('⚠️ [AuthContext] Error consultando profiles:', profileError.message);
      } else if (pData) {
        profileData = pData;
      }

      if (commitState) {
        setRole(detectedRole);
        setProfile(profileData);
      }

      return { profile: profileData, role: detectedRole, roleVerified };
    } catch (err) {
      console.error('❌ [AuthContext] Error inesperado en fetchUserData:', err);
      if (commitState) {
        setRole(null);
        setProfile(null);
      }
      return { profile: null, role: null, roleVerified: false };
    }
  };

  useEffect(() => {
    let mounted = true;

    const syncSessionAndRole = async (targetSession) => {
      if (!mounted) return;

      if (targetSession?.user) {
        await fetchUserData(targetSession.user.id);
        if (!mounted) return;
        setSession(targetSession);
        setUser(targetSession.user);
      } else {
        setSession(null);
        setUser(null);
        setProfile(null);
        setRole(null);
      }

      if (mounted) {
        setLoading(false);
      }
    };

    // 1. Inicialización de sesión
    supabase.auth.getSession().then(({ data: { session: currentSession }, error }) => {
      if (error) {
        console.warn('⚠️ [AuthContext] Error obteniendo sesión inicial:', error.message);
      }
      syncSessionAndRole(currentSession);
    }).catch((err) => {
      console.error('❌ [AuthContext] Excepción al inicializar sesión:', err);
      if (mounted) setLoading(false);
    });

    // 2. Suscripción a cambios de autenticación
    const { data: { subscription } } = supabase.auth.onAuthStateChange(
      async (event, newSession) => {
        if (!mounted) return;
        if (event === 'INITIAL_SESSION') return;
        // Evitar publicar sesión/rol prematuramente mientras login() verifica compatibilidad de rol
        if (verifyingLoginRef.current && event === 'SIGNED_IN') return;
        await syncSessionAndRole(newSession);
      }
    );

    return () => {
      mounted = false;
      subscription?.unsubscribe();
    };
  }, []);

  /**
   * Resuelve el correo para autenticación:
   * Admite correo directo o código institucional (@ugb.edu.sv por retrocompatibilidad).
   */
  const resolveEmailFromIdentifier = (identifier) => {
    const clean = (identifier || '').trim();
    if (!clean) return '';
    if (clean.includes('@')) {
      return clean.toLowerCase();
    }
    return `${clean.toLowerCase()}@ugb.edu.sv`;
  };

  /**
   * Inicio de sesión con validación estricta de rol real en Supabase (Estudiante vs Administrador).
   * - Nunca confía en el selector visual para otorgar permisos: consulta public.user_roles.
   * - Si expectedMode ('student' | 'admin') se especifica y no coincide con el rol real (o el rol no es válido),
   *   cierra inmediatamente la sesión en Supabase antes de publicar estado autenticado, evitando redirecciones prematuras.
   */
  const login = async (identifier, password, expectedMode = null) => {
    const cleanId = (identifier || '').trim();
    const cleanPass = (password || '').trim();

    if (!cleanId || !cleanPass) {
      return { success: false, error: 'Por favor ingresa tu correo y contraseña.' };
    }

    verifyingLoginRef.current = true;

    try {
      const emailToUse = resolveEmailFromIdentifier(cleanId);

      const { data, error } = await supabase.auth.signInWithPassword({
        email: emailToUse,
        password: cleanPass,
      });

      if (error) {
        console.warn('⚠️ [AuthContext] Error al iniciar sesión:', error.message);
        return { success: false, error: 'Usuario o contraseña incorrectos.' };
      }

      if (data?.user) {
        const {
          role: verifiedRole,
          profile: verifiedProfile,
          roleVerified,
        } = await fetchUserData(data.user.id, { commitState: false });

        const canonicalExpected =
          expectedMode === 'admin' || expectedMode === 'student' ? expectedMode : null;

        // 1. Si el rol es desconocido o no pudo resolverse en Supabase, rechazar de forma segura e invalidar sesión
        if (!roleVerified || !verifiedRole) {
          await supabase.auth.signOut().catch(() => {});
          setUser(null);
          setSession(null);
          setProfile(null);
          setRole(null);
          return {
            success: false,
            code: 'unresolved_role',
            error: ROLE_UNRESOLVED_ERROR_MSG,
          };
        }

        // 2. Si el rol real no coincide con la opción seleccionada en LoginPage, cerrar sesión inmediatamente
        if (canonicalExpected && verifiedRole !== canonicalExpected) {
          await supabase.auth.signOut().catch(() => {});
          setUser(null);
          setSession(null);
          setProfile(null);
          setRole(null);
          return {
            success: false,
            code: 'role_mismatch',
            error:
              canonicalExpected === 'student'
                ? ROLE_MISMATCH_ADMIN_IN_STUDENT_MSG
                : ROLE_MISMATCH_STUDENT_IN_ADMIN_MSG,
          };
        }

        // 3. Rol válido y coincidente: publicar sesión autenticada de forma atómica
        setRole(verifiedRole);
        setProfile(verifiedProfile);
        setSession(data.session);
        setUser(data.user);

        return {
          success: true,
          role: verifiedRole,
          profile: verifiedProfile,
          user: data.user,
        };
      }

      return { success: false, error: 'No se pudo obtener información del usuario.' };
    } catch (err) {
      console.error('❌ [AuthContext] Excepción en login:', err);
      await supabase.auth.signOut().catch(() => {});
      setUser(null);
      setSession(null);
      setProfile(null);
      setRole(null);
      return { success: false, error: 'Ocurrió un error inesperado al intentar iniciar sesión.' };
    } finally {
      verifyingLoginRef.current = false;
    }
  };

  /**
   * Registro de Estudiante
   * Solicita: nombres, apellidos, correo, contraseña, confirmar contraseña.
   * Asignación automática: role = student (mediante trigger seguro en base de datos).
   */
  const registerStudent = async ({
    nombres,
    apellidos,
    nombre, // retrocompatibilidad si llega agrupado
    codigo,
    email,
    correo,
    password,
    confirmPassword,
  }) => {
    // Resolver nombres y apellidos
    let cleanNombres = (nombres || '').trim();
    let cleanApellidos = (apellidos || '').trim();

    if (!cleanNombres && nombre) {
      const parts = nombre.trim().split(' ');
      cleanNombres = parts[0] || '';
      cleanApellidos = parts.slice(1).join(' ') || '';
    }

    const cleanEmail = (email || correo || '').trim().toLowerCase();

    if (!cleanNombres) {
      return { success: false, field: 'nombres', error: 'Los nombres son obligatorios.' };
    }

    if (!cleanApellidos) {
      return { success: false, field: 'apellidos', error: 'Los apellidos son obligatorios.' };
    }

    if (!cleanEmail || !cleanEmail.includes('@')) {
      return { success: false, field: 'email', error: 'Ingresa un correo electrónico válido.' };
    }

    if (!password) {
      return { success: false, field: 'password', error: 'La contraseña es obligatoria.' };
    }

    if (password.length < 6) {
      return { success: false, field: 'password', error: 'La contraseña debe tener al menos 6 caracteres.' };
    }

    if (!confirmPassword) {
      return { success: false, field: 'confirmPassword', error: 'Por favor confirma tu contraseña.' };
    }

    if (password !== confirmPassword) {
      return { success: false, field: 'confirmPassword', error: 'Las contraseñas no coinciden.' };
    }

    const fullName = `${cleanNombres} ${cleanApellidos}`.trim();

    try {
      const { data, error } = await supabase.auth.signUp({
        email: cleanEmail,
        password,
        options: {
          data: {
            nombres: cleanNombres,
            apellidos: cleanApellidos,
            nombre: fullName,
            full_name: fullName,
            codigo: (codigo || '').trim() || null,
          },
        },
      });

      if (error) {
        const msg = (error.message || '').toLowerCase();
        if (msg.includes('already registered') || msg.includes('user already registered')) {
          return { success: false, field: 'email', error: 'Este correo ya está registrado.' };
        }
        if (msg.includes('rate limit')) {
          return { success: false, error: 'Límite de solicitudes alcanzado. Espera un momento antes de reintentar.' };
        }
        return { success: false, error: 'No fue posible crear la cuenta de estudiante.' };
      }

      if (data?.user) {
        await fetchUserData(data.user.id);
      }

      return {
        success: true,
        user: data.user,
        message: 'La cuenta fue creada correctamente.',
      };
    } catch (err) {
      console.error('❌ [AuthContext] Excepción en registerStudent:', err);
      return { success: false, error: 'Ocurrió un error inesperado al registrar el estudiante.' };
    }
  };

  /**
   * Registro de Administrador
   * Solicita: nombres, apellidos, correo, contraseña, confirmar contraseña, código administrativo.
   * El código administrativo se valida exclusivamente en el lado seguro mediante la RPC de Supabase.
   */
  const registerAdmin = async ({
    nombres,
    apellidos,
    nombre,
    email,
    correo,
    password,
    confirmPassword,
    adminInviteCode,
  }) => {
    let cleanNombres = (nombres || '').trim();
    let cleanApellidos = (apellidos || '').trim();

    if (!cleanNombres && nombre) {
      const parts = nombre.trim().split(' ');
      cleanNombres = parts[0] || '';
      cleanApellidos = parts.slice(1).join(' ') || '';
    }

    const cleanEmail = (email || correo || '').trim().toLowerCase();
    const cleanCode = (adminInviteCode || '').trim();

    if (!cleanNombres) {
      return { success: false, field: 'nombres', error: 'Los nombres son obligatorios.' };
    }

    if (!cleanApellidos) {
      return { success: false, field: 'apellidos', error: 'Los apellidos son obligatorios.' };
    }

    if (!cleanEmail || !cleanEmail.includes('@')) {
      return { success: false, field: 'email', error: 'Ingresa un correo electrónico válido.' };
    }

    if (!password) {
      return { success: false, field: 'password', error: 'La contraseña es obligatoria.' };
    }

    if (password.length < 6) {
      return { success: false, field: 'password', error: 'La contraseña debe tener al menos 6 caracteres.' };
    }

    if (!confirmPassword) {
      return { success: false, field: 'confirmPassword', error: 'Por favor confirma tu contraseña.' };
    }

    if (password !== confirmPassword) {
      return { success: false, field: 'confirmPassword', error: 'Las contraseñas no coinciden.' };
    }

    if (!cleanCode) {
      return { success: false, field: 'adminInviteCode', error: 'El código de autorización es obligatorio.' };
    }

    try {
      // 1. Validar el código de autorización en el servidor seguro de Supabase (RPC)
      const authCheck = await validateAdminAuthorizationCode(cleanCode);
      if (!authCheck.valid) {
        return {
          success: false,
          field: 'adminInviteCode',
          error: 'Código administrativo incorrecto.',
        };
      }

      const fullName = `${cleanNombres} ${cleanApellidos}`.trim();

      // 2. Crear la cuenta de usuario en Supabase Auth
      const { data, error } = await supabase.auth.signUp({
        email: cleanEmail,
        password,
        options: {
          data: {
            nombres: cleanNombres,
            apellidos: cleanApellidos,
            nombre: fullName,
            full_name: fullName,
          },
        },
      });

      if (error) {
        const msg = (error.message || '').toLowerCase();
        if (msg.includes('already registered') || msg.includes('user already registered')) {
          return { success: false, field: 'email', error: 'Este correo ya está registrado.' };
        }
        return { success: false, error: 'No fue posible crear la cuenta administrativa.' };
      }

      if (!data?.user) {
        return { success: false, error: 'No se pudo crear la cuenta de administrador.' };
      }

      // 3. Garantizar sesión activa para invocar la promoción segura
      if (!data.session) {
        await supabase.auth.signInWithPassword({
          email: cleanEmail,
          password,
        });
      }

      // 4. Promover a role = 'admin' en PostgreSQL mediante RPC protegida
      const rpcResult = await supabase.rpc('verify_and_assign_admin_role', {
        p_invite_code: cleanCode,
      });

      if (rpcResult.error || rpcResult.data?.success === false) {
        console.warn('⚠️ Fallo en verify_and_assign_admin_role:', rpcResult.error || rpcResult.data?.error);
      }

      await fetchUserData(data.user.id);

      return {
        success: true,
        user: data.user,
        role: 'admin',
        message: 'Cuenta de administrador creada y autorizada correctamente.',
      };
    } catch (err) {
      console.error('❌ [AuthContext] Excepción en registerAdmin:', err);
      return { success: false, error: 'Ocurrió un error al procesar el registro administrativo.' };
    }
  };

  /**
   * Cierre de sesión seguro
   */
  const logout = async () => {
    try {
      await supabase.auth.signOut();
    } catch (err) {
      console.error('❌ [AuthContext] Error en logout:', err);
    } finally {
      setUser(null);
      setSession(null);
      setProfile(null);
      setRole(null);
    }
  };

  /**
   * Restablecimiento de contraseña
   */
  const resetPassword = async (email) => {
    const cleanEmail = (email || '').trim().toLowerCase();

    if (!cleanEmail || !cleanEmail.includes('@')) {
      return { success: false, error: 'Ingresa un correo electrónico válido.' };
    }

    try {
      const { error } = await supabase.auth.resetPasswordForEmail(cleanEmail, {
        redirectTo: `${window.location.origin}/login`,
      });

      if (error) {
        return { success: false, error: 'No fue posible enviar el enlace de recuperación.' };
      }

      return {
        success: true,
        message: 'Se ha enviado un enlace de recuperación a tu correo.',
      };
    } catch (err) {
      console.error('❌ [AuthContext] Excepción en resetPassword:', err);
      return { success: false, error: 'Error al solicitar restablecimiento de contraseña.' };
    }
  };

  const value = useMemo(() => ({
    user,
    session,
    profile,
    role,
    loading,
    isAuthenticated: !!user,
    isAdmin: role === 'admin' || role === 'administrador',
    login,
    registerStudent,
    registerAdmin,
    logout,
    resetPassword,
    refreshUserData: () => user && fetchUserData(user.id),
  }), [
    user,
    session,
    profile,
    role,
    loading,
    login,
    registerStudent,
    registerAdmin,
    logout,
    resetPassword,
  ]);

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth() {
  const context = useContext(AuthContext);
  if (!context) {
    throw new Error('useAuth debe ser utilizado dentro de un AuthProvider');
  }
  return context;
}
