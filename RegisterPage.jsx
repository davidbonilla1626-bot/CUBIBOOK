import React, { useState } from 'react';
import { Link, useNavigate, Navigate, useLocation } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import {
  BookOpenCheck,
  Lock,
  User,
  Mail,
  Eye,
  EyeOff,
  AlertCircle,
  CheckCircle2,
  Loader2,
  ArrowRight,
  Shield,
  KeyRound,
  IdCard,
  ArrowLeft,
  GraduationCap
} from 'lucide-react';

const STUDENT_SUCCESS_MESSAGE = 'La cuenta fue creada correctamente.';
const ADMIN_SUCCESS_MESSAGE = 'Cuenta de administrador creada y autorizada correctamente.';

function validateStudentForm({ codigo, email, nombre, password, confirmPassword }) {
  const errors = {};
  const cleanCodigo = codigo.trim().toUpperCase();
  const cleanEmail = email.trim().toLowerCase();

  if (!cleanCodigo) {
    errors.codigo = 'El código de estudiante es obligatorio.';
  }

  if (!cleanEmail) {
    errors.email = 'El correo institucional es obligatorio.';
  } else if (!cleanEmail.endsWith('@ugb.edu.sv') || !cleanEmail.includes('@')) {
    errors.email = 'El correo institucional no tiene un formato válido.';
  } else if (cleanCodigo && cleanEmail !== `${cleanCodigo.toLowerCase()}@ugb.edu.sv`) {
    errors.email = `El correo debe corresponder al código de estudiante (${cleanCodigo}@ugb.edu.sv).`;
  }

  if (!nombre.trim()) {
    errors.nombre = 'El nombre completo es obligatorio.';
  }

  if (!password) {
    errors.password = 'La contraseña es obligatoria.';
  } else if (password.length < 6) {
    errors.password = 'La contraseña debe tener al menos 6 caracteres.';
  }

  if (!confirmPassword) {
    errors.confirmPassword = 'Por favor confirma tu contraseña.';
  } else if (password !== confirmPassword) {
    errors.confirmPassword = 'Las contraseñas no coinciden.';
  }

  return errors;
}

function validateAdminForm({ email, nombre, password, confirmPassword, adminInviteCode }) {
  const errors = {};
  const cleanEmail = email.trim().toLowerCase();

  if (!nombre.trim()) {
    errors.nombre = 'El nombre completo es obligatorio.';
  }

  if (!cleanEmail) {
    errors.email = 'El correo institucional es obligatorio.';
  } else if (!cleanEmail.includes('@')) {
    errors.email = 'Ingresa un correo institucional válido.';
  }

  if (!password) {
    errors.password = 'La contraseña es obligatoria.';
  } else if (password.length < 6) {
    errors.password = 'La contraseña debe tener al menos 6 caracteres.';
  }

  if (!confirmPassword) {
    errors.confirmPassword = 'Por favor confirma tu contraseña.';
  } else if (password !== confirmPassword) {
    errors.confirmPassword = 'Las contraseñas no coinciden.';
  }

  if (!adminInviteCode.trim()) {
    errors.adminInviteCode = 'El código de autorización es obligatorio.';
  }

  return errors;
}

async function executeStudentRegistration(registerStudent, form) {
  try {
    return await registerStudent({
      codigo: form.codigo.trim().toUpperCase(),
      nombre: form.nombre.trim(),
      email: form.email.trim().toLowerCase(),
      password: form.password,
      confirmPassword: form.confirmPassword
    });
  } catch {
    return {
      success: false,
      error: 'Ocurrió un error inesperado al procesar el registro.'
    };
  }
}

async function executeAdminRegistration(registerAdmin, form) {
  try {
    return await registerAdmin({
      nombre: form.nombre.trim(),
      email: form.email.trim().toLowerCase(),
      password: form.password,
      confirmPassword: form.confirmPassword,
      adminInviteCode: form.adminInviteCode.trim()
    });
  } catch {
    return {
      success: false,
      error: 'Ocurrió un error al procesar el registro administrativo.'
    };
  }
}

function applyRegistrationError(result, setFieldErrors, setGlobalError) {
  if (result.field) {
    setFieldErrors({ [result.field]: result.error });
    return;
  }

  setGlobalError(result.error);
}

function getRedirectState(mode, codigo, email) {
  const isStudent = mode === 'student';

  return {
    message: isStudent
      ? 'La cuenta fue creada correctamente. Ya puedes iniciar sesión con tu código de estudiante y contraseña.'
      : 'Cuenta administrativa autorizada. Ya puedes iniciar sesión con tus credenciales para acceder al panel administrativo.',
    prefillIdentifier: isStudent ? codigo.trim().toUpperCase() : email.trim().toLowerCase(),
    prefillMode: mode
  };
}

function handleRegistrationResult({
  result,
  mode,
  codigo,
  email,
  navigate,
  setSuccessMessage,
  setFieldErrors,
  setGlobalError
}) {
  if (!result.success) {
    applyRegistrationError(result, setFieldErrors, setGlobalError);
    return;
  }

  const redirectState = getRedirectState(mode, codigo, email);
  setSuccessMessage(
    mode === 'student' ? STUDENT_SUCCESS_MESSAGE : ADMIN_SUCCESS_MESSAGE
  );

  setTimeout(() => {
    navigate('/login', { state: redirectState });
  }, 1400);
}

function BrandHeader() {
  return (
    <div className="sm:mx-auto sm:w-full sm:max-w-md text-center">
      <Link
        to="/"
        className="inline-flex items-center justify-center w-14 h-14 rounded-2xl bg-[#070B75] text-white shadow-md mb-3 ring-4 ring-[#1C22CF]/15 hover:bg-[#1C22CF] transition-colors"
      >
        <BookOpenCheck className="w-8 h-8 text-[#DDE2FF]" />
      </Link>
      <h1 className="text-3xl font-extrabold text-[#070B75] tracking-tight">
        Cubi<span className="text-[#1C22CF]">Book</span>
      </h1>
      <p className="mt-1 text-sm text-[#6B7280] font-medium">
        Reserva de cubículos de estudio
      </p>
    </div>
  );
}

function RegistrationHeader({ mode, switchMode }) {
  const isStudent = mode === 'student';
  return (
    <div className="mb-5 space-y-4">
      <div
        role="radiogroup"
        aria-label="Tipo de registro de cuenta"
        data-testid="register-mode-radiogroup"
        className="grid grid-cols-2 gap-1.5 p-1 rounded-xl bg-[#EEF1F8] border border-[#D9DEEA]"
      >
        <button
          type="button"
          role="radio"
          aria-checked={isStudent}
          data-testid="register-mode-radio-student"
          onClick={() => switchMode('student')}
          className={`flex items-center justify-center gap-1.5 py-2 px-3 rounded-lg text-xs font-semibold transition-all focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 ${
            isStudent
              ? 'bg-[#1C22CF] text-[#FFFFFF] shadow-xs'
              : 'text-[#070B75] hover:bg-[#FFFFFF]/70'
          }`}
        >
          <GraduationCap className="w-3.5 h-3.5" />
          <span>Estudiante</span>
        </button>

        <button
          type="button"
          role="radio"
          aria-checked={!isStudent}
          data-testid="register-mode-radio-admin"
          onClick={() => switchMode('admin')}
          className={`flex items-center justify-center gap-1.5 py-2 px-3 rounded-lg text-xs font-semibold transition-all focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 ${
            !isStudent
              ? 'bg-[#070B75] text-[#FFFFFF] shadow-xs'
              : 'text-[#070B75] hover:bg-[#FFFFFF]/70'
          }`}
        >
          <Shield className="w-3.5 h-3.5" />
          <span>Administrador</span>
        </button>
      </div>

      <div className="flex items-start justify-between">
        <div>
          <h2 className="text-xl font-bold text-[#070B75] tracking-tight">
            {isStudent ? 'Crear cuenta de estudiante' : 'Registrar Administrador'}
          </h2>
          <p className="mt-1 text-xs text-[#6B7280]">
            {isStudent
              ? 'Completa tus datos para reservar espacios de estudio'
              : 'Registro protegido con código de autorización'}
          </p>
        </div>

        {!isStudent ? (
          <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-[10px] font-bold bg-amber-50 text-amber-800 border border-amber-200">
            <Shield className="w-3 h-3 text-amber-600" />
            Admin
          </span>
        ) : (
          <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-[10px] font-bold bg-[#1C22CF]/10 text-[#1C22CF] border border-[#1C22CF]/20">
            <GraduationCap className="w-3.5 h-3.5 text-[#1C22CF]" />
            Estudiante
          </span>
        )}
      </div>
    </div>
  );
}

function RegistrationNotifications({ successMessage, globalError }) {
  return (
    <>
      {/* Global Success Notification */}

      {successMessage && (

        <div className="mb-5 p-3.5 rounded-lg bg-emerald-50 border border-emerald-200 flex items-start gap-3 text-emerald-800 text-xs animate-fadeIn">

          <CheckCircle2 className="w-4 h-4 text-emerald-600 mt-0.5 flex-shrink-0" />

          <div>

            <p className="font-semibold">{successMessage}</p>

            <p className="text-[11px] text-emerald-700 mt-0.5">Redirigiendo a inicio de sesión...</p>

          </div>

        </div>

      )}



      {/* Global Error Notification */}

      {globalError && (

        <div className="mb-5 p-3.5 rounded-lg bg-rose-50 border border-rose-200 flex items-start gap-3 text-rose-800 text-xs animate-fadeIn">

          <AlertCircle className="w-4 h-4 text-rose-600 mt-0.5 flex-shrink-0" />

          <span>{globalError}</span>

        </div>

      )}
    </>
  );
}

function StudentFields({
  codigo,
  email,
  nombre,
  fieldErrors,
  handleCodigoChange,
  handleEmailChange,
  setNombre,
  setFieldErrors
}) {
  return (
    <>

      {/* 1. Código de Estudiante */}

      <div>

        <label

          htmlFor="codigo"

          className="block text-xs font-semibold text-slate-700 uppercase tracking-wider mb-1.5"

        >

          Código de estudiante <span className="text-rose-500">*</span>

        </label>

        <div className="relative rounded-lg shadow-sm">

          <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-slate-400">

            <IdCard className="w-4 h-4" />

          </div>

          <input

            id="codigo"

            name="codigo"

            type="text"

            autoComplete="off"

            required

            value={codigo}

            onChange={(e) => handleCodigoChange(e.target.value)}

            placeholder="Ej: SMSS010124"

            className={`block w-full pl-9 pr-3 py-2.5 bg-slate-50 border rounded-lg text-sm text-slate-800 placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cubibook-navy focus:bg-white transition-all ${fieldErrors.codigo ? 'border-rose-400 focus:ring-rose-400' : 'border-slate-200'

              }`}

          />

        </div>

        {fieldErrors.codigo && (

          <p className="mt-1 text-xs text-rose-600 flex items-center gap-1">

            <AlertCircle className="w-3.5 h-3.5 inline flex-shrink-0" />

            <span>{fieldErrors.codigo}</span>

          </p>

        )}

      </div>



      {/* 2. Correo Institucional */}

      <div>

        <label

          htmlFor="email"

          className="block text-xs font-semibold text-slate-700 uppercase tracking-wider mb-1.5"

        >

          Correo institucional <span className="text-rose-500">*</span>

        </label>

        <div className="relative rounded-lg shadow-sm">

          <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-slate-400">

            <Mail className="w-4 h-4" />

          </div>

          <input

            id="email"

            name="email"

            type="email"

            required

            value={email}

            onChange={(e) => handleEmailChange(e.target.value)}

            placeholder="SMSS010124@ugb.edu.sv"

            className={`block w-full pl-9 pr-3 py-2.5 bg-slate-50 border rounded-lg text-sm text-slate-800 placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cubibook-navy focus:bg-white transition-all ${fieldErrors.email ? 'border-rose-400 focus:ring-rose-400' : 'border-slate-200'

              }`}

          />

        </div>

        {fieldErrors.email ? (

          <p className="mt-1 text-xs text-rose-600 flex items-center gap-1">

            <AlertCircle className="w-3.5 h-3.5 inline flex-shrink-0" />

            <span>{fieldErrors.email}</span>

          </p>

        ) : (

          <p className="mt-1 text-[11px] text-slate-400">

            Formato institucional: CODIGO@ugb.edu.sv (debe coincidir con tu código).

          </p>

        )}

      </div>



      {/* 3. Nombre Completo */}

      <div>

        <label

          htmlFor="nombre"

          className="block text-xs font-semibold text-slate-700 uppercase tracking-wider mb-1.5"

        >

          Nombre completo <span className="text-rose-500">*</span>

        </label>

        <div className="relative rounded-lg shadow-sm">

          <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-slate-400">

            <User className="w-4 h-4" />

          </div>

          <input

            id="nombre"

            name="nombre"

            type="text"

            required

            value={nombre}

            onChange={(e) => {

              setNombre(e.target.value);

              if (fieldErrors.nombre) setFieldErrors({ ...fieldErrors, nombre: null });

            }}

            placeholder="Ej: Carlos Mendoza Gómez"

            className={`block w-full pl-9 pr-3 py-2.5 bg-slate-50 border rounded-lg text-sm text-slate-800 placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cubibook-navy focus:bg-white transition-all ${fieldErrors.nombre ? 'border-rose-400 focus:ring-rose-400' : 'border-slate-200'

              }`}

          />

        </div>

        {fieldErrors.nombre && (

          <p className="mt-1 text-xs text-rose-600 flex items-center gap-1">

            <AlertCircle className="w-3.5 h-3.5 inline flex-shrink-0" />

            <span>{fieldErrors.nombre}</span>

          </p>

        )}

      </div>

    </>
  );
}

function AdminFields({
  nombre,
  email,
  adminInviteCode,
  fieldErrors,
  setNombre,
  setEmail,
  setAdminInviteCode,
  showAdminCode,
  setShowAdminCode,
  setFieldErrors
}) {
  return (
    <>

      {/* 1. Nombre Completo Administrador */}

      <div>

        <label

          htmlFor="adminNombre"

          className="block text-xs font-semibold text-slate-700 uppercase tracking-wider mb-1.5"

        >

          Nombre completo <span className="text-rose-500">*</span>

        </label>

        <div className="relative rounded-lg shadow-sm">

          <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-slate-400">

            <User className="w-4 h-4" />

          </div>

          <input

            id="adminNombre"

            name="adminNombre"

            type="text"

            required

            value={nombre}

            onChange={(e) => {

              setNombre(e.target.value);

              if (fieldErrors.nombre) setFieldErrors({ ...fieldErrors, nombre: null });

            }}

            placeholder="Ej: Licda. María Rodríguez"

            className={`block w-full pl-9 pr-3 py-2.5 bg-slate-50 border rounded-lg text-sm text-slate-800 placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cubibook-navy focus:bg-white transition-all ${fieldErrors.nombre ? 'border-rose-400 focus:ring-rose-400' : 'border-slate-200'

              }`}

          />

        </div>

        {fieldErrors.nombre && (

          <p className="mt-1 text-xs text-rose-600 flex items-center gap-1">

            <AlertCircle className="w-3.5 h-3.5 inline flex-shrink-0" />

            <span>{fieldErrors.nombre}</span>

          </p>

        )}

      </div>



      {/* 2. Correo Institucional Administrador */}

      <div>

        <label

          htmlFor="adminEmail"

          className="block text-xs font-semibold text-slate-700 uppercase tracking-wider mb-1.5"

        >

          Correo institucional <span className="text-rose-500">*</span>

        </label>

        <div className="relative rounded-lg shadow-sm">

          <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-slate-400">

            <Mail className="w-4 h-4" />

          </div>

          <input

            id="adminEmail"

            name="adminEmail"

            type="email"

            required

            value={email}

            onChange={(e) => {

              setEmail(e.target.value);

              if (fieldErrors.email) setFieldErrors({ ...fieldErrors, email: null });

            }}

            placeholder="admin@ugb.edu.sv"

            className={`block w-full pl-9 pr-3 py-2.5 bg-slate-50 border rounded-lg text-sm text-slate-800 placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cubibook-navy focus:bg-white transition-all ${fieldErrors.email ? 'border-rose-400 focus:ring-rose-400' : 'border-slate-200'

              }`}

          />

        </div>

        {fieldErrors.email && (

          <p className="mt-1 text-xs text-rose-600 flex items-center gap-1">

            <AlertCircle className="w-3.5 h-3.5 inline flex-shrink-0" />

            <span>{fieldErrors.email}</span>

          </p>

        )}

      </div>



      {/* 3. Código de Autorización Administrativa */}

      <div>

        <label

          htmlFor="adminInviteCode"

          className="block text-xs font-semibold text-slate-700 uppercase tracking-wider mb-1.5"

        >

          Código de autorización administrativa <span className="text-rose-500">*</span>

        </label>

        <div className="relative rounded-lg shadow-sm">

          <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-amber-600">

            <KeyRound className="w-4 h-4" />

          </div>

          <input

            id="adminInviteCode"

            name="adminInviteCode"

            type={showAdminCode ? 'text' : 'password'}

            required

            value={adminInviteCode}

            onChange={(e) => {

              setAdminInviteCode(e.target.value);

              if (fieldErrors.adminInviteCode) setFieldErrors({ ...fieldErrors, adminInviteCode: null });

            }}

            placeholder="Código privado otorgado por biblioteca"

            className={`block w-full pl-9 pr-10 py-2.5 bg-amber-50/40 border rounded-lg text-sm text-slate-800 placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-amber-500 focus:bg-white transition-all ${fieldErrors.adminInviteCode ? 'border-rose-400 focus:ring-rose-400' : 'border-amber-200'

              }`}

          />

          <button

            type="button"

            onClick={() => setShowAdminCode(!showAdminCode)}

            className="absolute inset-y-0 right-0 pr-3 flex items-center text-slate-400 hover:text-slate-600 focus:outline-none"

            aria-label={showAdminCode ? 'Ocultar código' : 'Mostrar código'}

          >

            {showAdminCode ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}

          </button>

        </div>

        {fieldErrors.adminInviteCode ? (

          <p className="mt-1 text-xs text-rose-600 flex items-center gap-1">

            <AlertCircle className="w-3.5 h-3.5 inline flex-shrink-0" />

            <span>{fieldErrors.adminInviteCode}</span>

          </p>

        ) : (

          <p className="mt-1 text-[11px] text-slate-400">

            Clave de autorización requerida para otorgar privilegios administrativos.

          </p>

        )}

      </div>

    </>
  );
}

function RegistrationModeFields(props) {
  const { mode } = props;

  if (mode === 'student') {
    return <StudentFields {...props} />;
  }

  return <AdminFields {...props} />;
}

function PasswordFields({
  password,
  confirmPassword,
  fieldErrors,
  setFieldErrors,
  setPassword,
  setConfirmPassword,
  showPassword,
  setShowPassword,
  showConfirmPassword,
  setShowConfirmPassword
}) {
  return (
    <>
      {/* Contraseña */}

      <div>

        <label

          htmlFor="password"

          className="block text-xs font-semibold text-slate-700 uppercase tracking-wider mb-1.5"

        >

          Contraseña <span className="text-rose-500">*</span>

        </label>

        <div className="relative rounded-lg shadow-sm">

          <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-slate-400">

            <Lock className="w-4 h-4" />

          </div>

          <input

            id="password"

            name="password"

            type={showPassword ? 'text' : 'password'}

            required

            value={password}

            onChange={(e) => {

              setPassword(e.target.value);

              if (fieldErrors.password) setFieldErrors({ ...fieldErrors, password: null });

            }}

            placeholder="Mínimo 6 caracteres"

            className={`block w-full pl-9 pr-10 py-2.5 bg-slate-50 border rounded-lg text-sm text-slate-800 placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cubibook-navy focus:bg-white transition-all ${fieldErrors.password ? 'border-rose-400 focus:ring-rose-400' : 'border-slate-200'

              }`}

          />

          <button

            type="button"

            onClick={() => setShowPassword(!showPassword)}

            className="absolute inset-y-0 right-0 pr-3 flex items-center text-slate-400 hover:text-slate-600 focus:outline-none"

            aria-label={showPassword ? 'Ocultar contraseña' : 'Mostrar contraseña'}

          >

            {showPassword ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}

          </button>

        </div>

        {fieldErrors.password && (

          <p className="mt-1 text-xs text-rose-600 flex items-center gap-1">

            <AlertCircle className="w-3.5 h-3.5 inline flex-shrink-0" />

            <span>{fieldErrors.password}</span>

          </p>

        )}

      </div>



      {/* Confirmar contraseña */}

      <div>

        <label

          htmlFor="confirmPassword"

          className="block text-xs font-semibold text-slate-700 uppercase tracking-wider mb-1.5"

        >

          Confirmar contraseña <span className="text-rose-500">*</span>

        </label>

        <div className="relative rounded-lg shadow-sm">

          <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-slate-400">

            <Lock className="w-4 h-4" />

          </div>

          <input

            id="confirmPassword"

            name="confirmPassword"

            type={showConfirmPassword ? 'text' : 'password'}

            required

            value={confirmPassword}

            onChange={(e) => {

              setConfirmPassword(e.target.value);

              if (fieldErrors.confirmPassword) setFieldErrors({ ...fieldErrors, confirmPassword: null });

            }}

            placeholder="Repite tu contraseña"

            className={`block w-full pl-9 pr-10 py-2.5 bg-slate-50 border rounded-lg text-sm text-slate-800 placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cubibook-navy focus:bg-white transition-all ${fieldErrors.confirmPassword ? 'border-rose-400 focus:ring-rose-400' : 'border-slate-200'

              }`}

          />

          <button

            type="button"

            onClick={() => setShowConfirmPassword(!showConfirmPassword)}

            className="absolute inset-y-0 right-0 pr-3 flex items-center text-slate-400 hover:text-slate-600 focus:outline-none"

            aria-label={showConfirmPassword ? 'Ocultar contraseña' : 'Mostrar contraseña'}

          >

            {showConfirmPassword ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}

          </button>

        </div>

        {fieldErrors.confirmPassword && (

          <p className="mt-1 text-xs text-rose-600 flex items-center gap-1">

            <AlertCircle className="w-3.5 h-3.5 inline flex-shrink-0" />

            <span>{fieldErrors.confirmPassword}</span>

          </p>

        )}

      </div>
    </>
  );
}

function SubmitButton({ mode, isSubmitting }) {
  return (
    <>
      {/* Botón de envío */}

      <div className="pt-2">

        <button

          type="submit"

          disabled={isSubmitting}

          className={`w-full flex items-center justify-center gap-2 py-2.5 px-4 border border-transparent rounded-lg shadow-sm text-sm font-semibold text-white transition-colors disabled:opacity-70 disabled:cursor-not-allowed ${mode === 'admin'

            ? 'bg-cubibook-navy hover:bg-slate-800 focus:ring-2 focus:ring-offset-2 focus:ring-amber-500'

            : 'bg-cubibook-navy hover:bg-cubibook-navy-light focus:ring-2 focus:ring-offset-2 focus:ring-cubibook-navy'

            }`}

        >

          {isSubmitting ? (

            <>

              <Loader2 className="w-4 h-4 animate-spin text-blue-200" />

              <span>Creando cuenta segura...</span>

            </>

          ) : (

            <>

              <span>{mode === 'student' ? 'Crear cuenta' : 'Registrar administrador'}</span>

              {mode === 'admin' ? (

                <Shield className="w-4 h-4 text-amber-400" />

              ) : (

                <ArrowRight className="w-4 h-4 text-blue-300" />

              )}

            </>

          )}

        </button>

      </div>
    </>
  );
}

function LoginLink({ mode }) {
  return (
    <>
      {/* Enlace hacia inicio de sesión */}

      <div className="mt-6 pt-5 border-t border-slate-100 text-center">

        <p className="text-xs text-slate-500">

          ¿Ya tienes una cuenta registrada?{' '}

          <Link

            to="/login"

            state={{ prefillMode: mode }}

            className="font-semibold text-cubibook-navy hover:text-blue-700 hover:underline"

          >

            Iniciar sesión

          </Link>

        </p>

      </div>
    </>
  );
}

function ModeSwitcher({ mode, switchMode }) {
  return (
    <>
      {/* Opción para alternar entre Estudiante y Administrador */}

      <div className="mt-4 pt-3 text-center border-t border-slate-100">

        {mode === 'student' ? (

          <button

            type="button"

            onClick={() => switchMode('admin')}

            className="text-xs text-slate-500 hover:text-cubibook-navy hover:underline inline-flex items-center gap-1.5 focus:outline-none font-medium"

          >

            <Shield className="w-3.5 h-3.5 text-amber-600" />

            <span>Registrar administrador</span>

          </button>

        ) : (

          <button

            type="button"

            onClick={() => switchMode('student')}

            className="text-xs text-slate-500 hover:text-cubibook-navy hover:underline inline-flex items-center gap-1.5 focus:outline-none font-medium"

          >

            <ArrowLeft className="w-3.5 h-3.5 text-blue-600" />

            <span>Volver al registro de estudiante</span>

          </button>

        )}

      </div>


    </>
  );
}

function FooterInfo() {
  return (
    <>
      {/* Footer info */}

      <p className="mt-6 text-center text-xs text-slate-500">

        CubiBook — Sistema Universitario de Reserva de Cubículos

      </p>
    </>
  );
}

export default function RegisterPage() {
  const {
    registerStudent,
    registerAdmin,
    isAuthenticated,
    loading: authLoading
  } = useAuth();

  const navigate = useNavigate();
  const location = useLocation();

  const [mode, setMode] = useState(location.state?.prefillMode || 'student');

  const [codigo, setCodigo] = useState('');
  const [nombre, setNombre] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [adminInviteCode, setAdminInviteCode] = useState('');

  const [emailManuallyEdited, setEmailManuallyEdited] = useState(false);

  const [showPassword, setShowPassword] = useState(false);
  const [showConfirmPassword, setShowConfirmPassword] = useState(false);
  const [showAdminCode, setShowAdminCode] = useState(false);

  const [fieldErrors, setFieldErrors] = useState({});
  const [globalError, setGlobalError] = useState(null);
  const [successMessage, setSuccessMessage] = useState(null);
  const [isSubmitting, setIsSubmitting] = useState(false);

  if (isAuthenticated && !authLoading) {
    return <Navigate to="/" replace />;
  }

  const switchMode = (newMode) => {
    setMode(newMode);
    setFieldErrors({});
    setGlobalError(null);
    setSuccessMessage(null);
    setPassword('');
    setConfirmPassword('');
    setAdminInviteCode('');
    setEmailManuallyEdited(false);
  };

  const handleCodigoChange = (val) => {
    const cleanVal = val.toUpperCase().replace(/\s+/g, '');
    setCodigo(cleanVal);

    if (fieldErrors.codigo) {
      setFieldErrors((prev) => ({ ...prev, codigo: null }));
    }

    if (!emailManuallyEdited) {
      setEmail(cleanVal ? `${cleanVal.toLowerCase()}@ugb.edu.sv` : '');

      if (fieldErrors.email) {
        setFieldErrors((prev) => ({ ...prev, email: null }));
      }
    }
  };

  const handleEmailChange = (val) => {
    setEmail(val);
    setEmailManuallyEdited(true);

    if (fieldErrors.email) {
      setFieldErrors((prev) => ({ ...prev, email: null }));
    }
  };

  const handleSubmit = async (e) => {
    e.preventDefault();
    setFieldErrors({});
    setGlobalError(null);
    setSuccessMessage(null);

    const form = {
      codigo,
      nombre,
      email,
      password,
      confirmPassword,
      adminInviteCode
    };

    const errors = mode === 'student'
      ? validateStudentForm(form)
      : validateAdminForm(form);

    if (Object.keys(errors).length > 0) {
      setFieldErrors(errors);
      return;
    }

    setIsSubmitting(true);

    const result = mode === 'student'
      ? await executeStudentRegistration(registerStudent, form)
      : await executeAdminRegistration(registerAdmin, form);

    handleRegistrationResult({
      result,
      mode,
      codigo,
      email,
      navigate,
      setSuccessMessage,
      setFieldErrors,
      setGlobalError
    });

    setIsSubmitting(false);
  };

  return (
    <div className="min-h-screen bg-[#F7F8FC] flex flex-col justify-center py-10 px-4 sm:px-6 lg:px-8 font-sans">
      <BrandHeader />

      <div className="mt-6 sm:mx-auto sm:w-full sm:max-w-md">
        <div className="bg-[#FFFFFF] py-8 px-6 shadow-md border border-[#D9DEEA] border-t-4 border-t-[#1C22CF] rounded-2xl sm:px-10">
          <RegistrationHeader mode={mode} switchMode={switchMode} />

          <RegistrationNotifications
            successMessage={successMessage}
            globalError={globalError}
          />

          <form className="space-y-4" onSubmit={handleSubmit} noValidate>
            <RegistrationModeFields
              mode={mode}
              codigo={codigo}
              email={email}
              nombre={nombre}
              adminInviteCode={adminInviteCode}
              fieldErrors={fieldErrors}
              handleCodigoChange={handleCodigoChange}
              handleEmailChange={handleEmailChange}
              setNombre={setNombre}
              setEmail={setEmail}
              setAdminInviteCode={setAdminInviteCode}
              showAdminCode={showAdminCode}
              setShowAdminCode={setShowAdminCode}
              setFieldErrors={setFieldErrors}
            />

            <PasswordFields
              password={password}
              confirmPassword={confirmPassword}
              fieldErrors={fieldErrors}
              setFieldErrors={setFieldErrors}
              setPassword={setPassword}
              setConfirmPassword={setConfirmPassword}
              showPassword={showPassword}
              setShowPassword={setShowPassword}
              showConfirmPassword={showConfirmPassword}
              setShowConfirmPassword={setShowConfirmPassword}
            />

            <SubmitButton mode={mode} isSubmitting={isSubmitting} />
          </form>

          <LoginLink mode={mode} />
          <ModeSwitcher mode={mode} switchMode={switchMode} />
        </div>

        <FooterInfo />
      </div>
    </div>
  );
}
