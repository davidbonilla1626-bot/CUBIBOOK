import React, { useState, useEffect } from 'react';
import { useNavigate, useLocation, Navigate, Link } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import {
  BookOpenCheck,
  Lock,
  Eye,
  EyeOff,
  AlertCircle,
  Loader2,
  ArrowRight,
  IdCard,
  CheckCircle2,
  HelpCircle,
  X,
  Shield,
  Mail,
  GraduationCap
} from 'lucide-react';

export const isAdminRole = (roleValue) => {
  const normalized = String(roleValue || '').toLowerCase().trim();
  return normalized === 'admin' || normalized === 'administrador';
};

export const isStudentRole = (roleValue) => {
  const normalized = String(roleValue || '').toLowerCase().trim();
  return normalized === 'student' || normalized === 'estudiante';
};

export const LOGIN_ROLE_MISMATCH_ADMIN_MSG =
  'Esta cuenta pertenece al personal administrativo. Selecciona la opción "Administrador" para iniciar sesión.';
export const LOGIN_ROLE_MISMATCH_STUDENT_MSG =
  'Esta cuenta pertenece a un estudiante. Selecciona la opción "Estudiante" para iniciar sesión.';
export const LOGIN_ROLE_UNRESOLVED_MSG =
  'No fue posible verificar los permisos de tu cuenta. Intenta nuevamente.';

export const getSafeDestination = (location) => {
  const from = location?.state?.from?.pathname;
  const isDestinationAdmin =
    from && (from === '/admin' || from.startsWith('/admin/'));

  return from && !isDestinationAdmin && from !== '/login' ? from : '/';
};

export const getAdminSafeDestination = (location) => {
  const from = location?.state?.from?.pathname;
  const isDestinationAdmin =
    from && (from === '/admin' || from.startsWith('/admin/'));

  return isDestinationAdmin ? from : '/admin';
};

const getLoginValidationErrors = (identifier, password, mode) => {
  const errors = {};

  if (!identifier.trim()) {
    errors.identifier =
      mode === 'student'
        ? 'El código de estudiante es obligatorio.'
        : 'Ingresa tu correo institucional de administrador.';
  }

  if (!password) {
    errors.password = 'Ingresa tu contraseña.';
  }

  return errors;
};

function LoginBrandHeader() {
  return (
    <div className="relative z-10 sm:mx-auto sm:w-full sm:max-w-md text-center">
      <Link
        to="/"
        className="inline-flex items-center justify-center w-14 h-14 rounded-2xl bg-[#070B75] text-white shadow-md mb-4 ring-4 ring-[#1C22CF]/15 hover:bg-[#1C22CF] transition-colors"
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

function LoginCardHeader({ mode, switchMode }) {
  const isStudent = mode === 'student';

  return (
    <div className="mb-5 space-y-4">
      <div
        role="radiogroup"
        aria-label="Tipo de cuenta para iniciar sesión"
        data-testid="login-mode-radiogroup"
        className="grid grid-cols-2 gap-1.5 p-1 rounded-xl bg-[#EEF1F8] border border-[#D9DEEA]"
      >
        <button
          type="button"
          role="radio"
          aria-checked={isStudent}
          data-testid="login-mode-radio-student"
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
          data-testid="login-mode-radio-admin"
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
            {isStudent ? 'Iniciar sesión' : 'Acceso Administrativo'}
          </h2>

          <p className="mt-1 text-xs text-[#6B7280]">
            {isStudent
              ? 'Ingresa tu código de estudiante y contraseña'
              : 'Acceso para personal autorizado de biblioteca'}
          </p>
        </div>

        {isStudent ? (
          <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-[10px] font-bold bg-[#1C22CF]/10 text-[#1C22CF] border border-[#1C22CF]/20 shadow-xs">
            <GraduationCap className="w-3.5 h-3.5 text-[#1C22CF]" />
            Estudiante
          </span>
        ) : (
          <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-[10px] font-bold bg-amber-50 text-amber-800 border border-amber-200 shadow-xs">
            <Shield className="w-3 h-3 text-amber-600" />
            Admin
          </span>
        )}
      </div>
    </div>
  );
}

function LoginNotice({ message, type }) {
  if (!message) {
    return null;
  }

  const isSuccess = type === 'success';

  return (
    <div
      className={
        isSuccess
          ? 'mb-5 p-3.5 rounded-lg bg-emerald-50 border border-emerald-200 flex items-start gap-3 text-emerald-800 text-xs animate-fadeIn'
          : 'mb-5 p-3.5 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 flex items-start gap-3 text-[#DC2626] text-xs animate-fadeIn'
      }
    >
      {isSuccess ? (
        <CheckCircle2 className="w-4 h-4 text-emerald-600 mt-0.5 flex-shrink-0" />
      ) : (
        <AlertCircle className="w-4 h-4 text-[#DC2626] mt-0.5 flex-shrink-0" />
      )}
      <span>{message}</span>
    </div>
  );
}

function IdentifierField({
  mode,
  identifier,
  fieldErrors,
  setIdentifier,
  setFieldErrors
}) {
  const isStudent = mode === 'student';
  const hasError = Boolean(fieldErrors.identifier);

  const handleChange = (e) => {
    setIdentifier(e.target.value);
    setFieldErrors((previous) => ({
      ...previous,
      identifier: null
    }));
  };

  return (
    <div>
      <label
        htmlFor="identifier"
        className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
      >
        {isStudent ? 'Código de estudiante' : 'Correo de administrador'}{' '}
        <span className="text-[#DC2626]">*</span>
      </label>

      <div className="relative rounded-lg shadow-xs">
        <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
          {isStudent ? (
            <IdCard className="w-4 h-4" />
          ) : (
            <Mail className="w-4 h-4" />
          )}
        </div>

        <input
          id="identifier"
          name="identifier"
          type={isStudent ? 'text' : 'email'}
          autoComplete="off"
          required
          value={identifier}
          onChange={handleChange}
          placeholder={isStudent ? 'Ej: SMSS010124' : 'admin@ugb.edu.sv'}
          className={`block w-full pl-9 pr-3 py-2.5 bg-[#FFFFFF] border rounded-lg text-sm text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 transition-all ${hasError
              ? 'border-[#DC2626] focus:border-[#DC2626] focus:ring-[#DC2626]/20'
              : 'border-[#D9DEEA] focus:border-[#1C22CF] focus:ring-[#1C22CF]/20'
            }`}
        />
      </div>

      {hasError && (
        <p className="mt-1 text-xs text-[#DC2626] flex items-center gap-1">
          <AlertCircle className="w-3.5 h-3.5 inline flex-shrink-0" />
          <span>{fieldErrors.identifier}</span>
        </p>
      )}
    </div>
  );
}

function PasswordField({
  password,
  showPassword,
  fieldErrors,
  setPassword,
  setFieldErrors,
  setShowPassword
}) {
  const hasError = Boolean(fieldErrors.password);

  const handleChange = (e) => {
    setPassword(e.target.value);
    setFieldErrors((previous) => ({
      ...previous,
      password: null
    }));
  };

  return (
    <div>
      <label
        htmlFor="password"
        className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1.5"
      >
        Contraseña <span className="text-[#DC2626]">*</span>
      </label>

      <div className="relative rounded-lg shadow-xs">
        <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-[#6B7280]">
          <Lock className="w-4 h-4" />
        </div>

        <input
          id="password"
          name="password"
          type={showPassword ? 'text' : 'password'}
          autoComplete="current-password"
          required
          value={password}
          onChange={handleChange}
          placeholder="••••••••"
          className={`block w-full pl-9 pr-10 py-2.5 bg-[#FFFFFF] border rounded-lg text-sm text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 transition-all ${hasError
              ? 'border-[#DC2626] focus:border-[#DC2626] focus:ring-[#DC2626]/20'
              : 'border-[#D9DEEA] focus:border-[#1C22CF] focus:ring-[#1C22CF]/20'
            }`}
        />

        <button
          type="button"
          onClick={() => setShowPassword((previous) => !previous)}
          className="absolute inset-y-0 right-0 pr-3 flex items-center text-[#6B7280] hover:text-[#1C22CF] focus:outline-none"
          aria-label={showPassword ? 'Ocultar contraseña' : 'Mostrar contraseña'}
        >
          {showPassword ? (
            <EyeOff className="w-4 h-4" />
          ) : (
            <Eye className="w-4 h-4" />
          )}
        </button>
      </div>

      {hasError && (
        <p className="mt-1 text-xs text-[#DC2626] flex items-center gap-1">
          <AlertCircle className="w-3.5 h-3.5 inline flex-shrink-0" />
          <span>{fieldErrors.password}</span>
        </p>
      )}
    </div>
  );
}

function SubmitButton({ mode, isSubmitting }) {
  const isAdmin = mode === 'admin';

  return (
    <div className="pt-2">
      <button
        type="submit"
        disabled={isSubmitting}
        className="w-full flex items-center justify-center gap-2 py-2.5 px-4 border border-transparent rounded-lg shadow-sm text-sm font-semibold text-[#FFFFFF] bg-[#1C22CF] hover:bg-[#161BB0] focus:outline-none focus:ring-2 focus:ring-offset-2 focus:ring-[#1C22CF] transition-colors disabled:opacity-70 disabled:cursor-not-allowed"
      >
        {isSubmitting ? (
          <>
            <Loader2 className="w-4 h-4 animate-spin text-[#DDE2FF]" />
            <span>Verificando credenciales...</span>
          </>
        ) : (
          <>
            <span>
              {isAdmin
                ? 'Iniciar sesión como administrador'
                : 'Iniciar sesión'}
            </span>
            {isAdmin ? (
              <Shield className="w-4 h-4 text-amber-300" />
            ) : (
              <ArrowRight className="w-4 h-4 text-[#DDE2FF]" />
            )}
          </>
        )}
      </button>
    </div>
  );
}

function LoginForm({
  mode,
  identifier,
  password,
  showPassword,
  fieldErrors,
  isSubmitting,
  setIdentifier,
  setPassword,
  setShowPassword,
  setFieldErrors,
  handleSubmit
}) {
  return (
    <form className="space-y-4" onSubmit={handleSubmit} noValidate>
      <IdentifierField
        mode={mode}
        identifier={identifier}
        fieldErrors={fieldErrors}
        setIdentifier={setIdentifier}
        setFieldErrors={setFieldErrors}
      />

      <PasswordField
        password={password}
        showPassword={showPassword}
        fieldErrors={fieldErrors}
        setPassword={setPassword}
        setFieldErrors={setFieldErrors}
        setShowPassword={setShowPassword}
      />

      <SubmitButton mode={mode} isSubmitting={isSubmitting} />
    </form>
  );
}

function LoginFooterOptions({ mode, switchMode, setShowForgotModal }) {
  const isStudent = mode === 'student';

  return (
    <div className="mt-6 pt-5 border-t border-[#EEF1F8] flex flex-col gap-2.5 text-center">
      {isStudent ? (
        <p className="text-xs text-[#6B7280]">
          ¿No tienes una cuenta?{' '}
          <Link
            to="/registro"
            className="font-semibold text-[#1C22CF] hover:text-[#161BB0] hover:underline"
          >
            Crear cuenta
          </Link>
        </p>
      ) : (
        <p className="text-xs text-[#6B7280]">
          ¿Nuevo administrador con código de autorización?{' '}
          <Link
            to="/registro"
            state={{ prefillMode: 'admin' }}
            className="font-semibold text-[#1C22CF] hover:text-[#161BB0] hover:underline"
          >
            Registrar administrador
          </Link>
        </p>
      )}

      <div>
        <button
          type="button"
          onClick={() => setShowForgotModal(true)}
          className="text-xs text-[#1C22CF] hover:text-[#161BB0] hover:underline focus:outline-none font-medium"
        >
          ¿Olvidaste tu contraseña?
        </button>
      </div>

      <div className="pt-3 mt-1 border-t border-[#EEF1F8]">
        {isStudent ? (
          <button
            type="button"
            onClick={() => switchMode('admin')}
            className="text-xs text-[#6B7280] hover:text-[#070B75] hover:underline inline-flex items-center gap-1.5 focus:outline-none font-medium"
          >
            <Shield className="w-3.5 h-3.5 text-amber-600" />
            <span>Acceso / registro administrativo</span>
          </button>
        ) : (
          <button
            type="button"
            onClick={() => switchMode('student')}
            className="text-xs text-[#6B7280] hover:text-[#1C22CF] hover:underline inline-flex items-center gap-1.5 focus:outline-none font-medium"
          >
            <GraduationCap className="w-3.5 h-3.5 text-[#1C22CF]" />
            <span>Volver a acceso de estudiante</span>
          </button>
        )}
      </div>
    </div>
  );
}

function ForgotPasswordModal({
  showForgotModal,
  forgotEmail,
  forgotSubmitting,
  forgotError,
  forgotSuccess,
  setForgotEmail,
  setShowForgotModal,
  setForgotError,
  setForgotSuccess,
  handleForgotPassword
}) {
  if (!showForgotModal) {
    return null;
  }

  const closeModal = () => {
    setShowForgotModal(false);
    setForgotError(null);
    setForgotSuccess(null);
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#070B75]/30 backdrop-blur-sm animate-fadeIn">
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#D9DEEA] shadow-xl max-w-sm w-full p-6 space-y-4">
        <div className="flex items-start justify-between">
          <div className="flex items-center gap-2">
            <div className="w-9 h-9 rounded-lg bg-[#EEF1F8] text-[#1C22CF] flex items-center justify-center border border-[#D9DEEA]">
              <HelpCircle className="w-5 h-5 text-[#1C22CF]" />
            </div>

            <div>
              <h3 className="text-base font-bold text-[#070B75]">
                Recuperar contraseña
              </h3>
              <p className="text-xs text-[#6B7280]">
                Recibe un enlace en tu correo
              </p>
            </div>
          </div>

          <button
            type="button"
            onClick={closeModal}
            className="p-1 rounded-lg text-[#6B7280] hover:text-[#070B75] focus:outline-none"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <p className="text-xs text-[#6B7280] leading-relaxed">
          Ingresa tu correo institucional registrado y te enviaremos las
          instrucciones oficiales de restablecimiento de contraseña vía
          Supabase.
        </p>

        {forgotSuccess && (
          <div className="p-3 rounded-lg bg-emerald-50 border border-emerald-200 text-xs text-emerald-800 flex items-start gap-2">
            <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0 mt-0.5" />
            <span>{forgotSuccess}</span>
          </div>
        )}

        {forgotError && (
          <div className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-xs text-[#DC2626] flex items-start gap-2">
            <AlertCircle className="w-4 h-4 text-[#DC2626] flex-shrink-0 mt-0.5" />
            <span>{forgotError}</span>
          </div>
        )}

        <form onSubmit={handleForgotPassword} className="space-y-3">
          <div>
            <label
              htmlFor="forgot-email"
              className="block text-xs font-semibold text-[#1F2937] uppercase tracking-wider mb-1"
            >
              Correo institucional
            </label>

            <input
              id="forgot-email"
              type="email"
              required
              value={forgotEmail}
              onChange={(e) => setForgotEmail(e.target.value)}
              placeholder="usuario@ugb.edu.sv"
              className="w-full px-3 py-2 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-sm text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
            />
          </div>

          <div className="flex justify-end gap-2 pt-2">
            <button
              type="button"
              onClick={() => setShowForgotModal(false)}
              className="px-3 py-1.5 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-xs font-semibold text-[#070B75] hover:bg-[#EEF1F8] transition-colors"
            >
              Cancelar
            </button>

            <button
              type="submit"
              disabled={forgotSubmitting}
              className="px-4 py-1.5 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-xs font-semibold text-[#FFFFFF] disabled:opacity-60 flex items-center gap-1.5 transition-colors"
            >
              {forgotSubmitting && (
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
              )}
              <span>Enviar enlace</span>
            </button>
          </div>
        </form>
      </div>
    </div>
  );
}

export default function LoginPage() {
  const {
    login,
    logout,
    resetPassword,
    isAuthenticated,
    role,
    loading: authLoading
  } = useAuth();

  const navigate = useNavigate();
  const location = useLocation();

  const [mode, setMode] = useState(
    location.state?.prefillMode || 'student'
  );
  const [identifier, setIdentifier] = useState('');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [fieldErrors, setFieldErrors] = useState({});
  const [globalError, setGlobalError] = useState(null);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [successNotice, setSuccessNotice] = useState(
    location.state?.message || null
  );
  const [showForgotModal, setShowForgotModal] = useState(false);
  const [forgotEmail, setForgotEmail] = useState('');
  const [forgotSubmitting, setForgotSubmitting] = useState(false);
  const [forgotError, setForgotError] = useState(null);
  const [forgotSuccess, setForgotSuccess] = useState(null);

  useEffect(() => {
    if (location.state?.prefillIdentifier) {
      setIdentifier(location.state.prefillIdentifier);
    }

    if (location.state?.prefillMode) {
      setMode(location.state.prefillMode);
    }

    if (location.state?.message) {
      setSuccessNotice(location.state.message);
    }
  }, [location.state]);

  // Evitar redirección prematura mientras se ejecuta el inicio de sesión y la validación del rol real
  if (!isSubmitting && isAuthenticated && !authLoading && (isAdminRole(role) || isStudentRole(role))) {
    if (isAdminRole(role)) {
      return <Navigate to={getAdminSafeDestination(location)} replace />;
    }

    return <Navigate to={getSafeDestination(location)} replace />;
  }

  const switchMode = (newMode) => {
    setMode(newMode);
    setFieldErrors({});
    setGlobalError(null);
  };

  const handleSubmit = async (e) => {
    e.preventDefault();
    setFieldErrors({});
    setGlobalError(null);
    setSuccessNotice(null);

    const errors = getLoginValidationErrors(identifier, password, mode);

    if (Object.keys(errors).length > 0) {
      setFieldErrors(errors);
      return;
    }

    setIsSubmitting(true);

    try {
      const result = await login(identifier.trim(), password, mode);

      if (!result || !result.success) {
        setGlobalError(result?.error || 'Usuario o contraseña incorrectos.');
        return;
      }

      const realIsAdmin = isAdminRole(result.role);
      const realIsStudent = isStudentRole(result.role);

      // 1. Si el rol real no se resolvió o es desconocido, invalidar sesión de forma segura
      if (!realIsAdmin && !realIsStudent) {
        if (typeof logout === 'function') {
          await logout().catch(() => {});
        }
        setGlobalError(LOGIN_ROLE_UNRESOLVED_MSG);
        return;
      }

      // 2. Verificar coincidencia estricta entre el rol real de Supabase y la opción seleccionada
      if (mode === 'student' && !realIsStudent) {
        if (typeof logout === 'function') {
          await logout().catch(() => {});
        }
        setGlobalError(LOGIN_ROLE_MISMATCH_ADMIN_MSG);
        return;
      }

      if (mode === 'admin' && !realIsAdmin) {
        if (typeof logout === 'function') {
          await logout().catch(() => {});
        }
        setGlobalError(LOGIN_ROLE_MISMATCH_STUDENT_MSG);
        return;
      }

      const destination = realIsAdmin
        ? getAdminSafeDestination(location)
        : getSafeDestination(location);

      navigate(destination, { replace: true });
    } catch {
      setGlobalError('Usuario o contraseña incorrectos.');
    } finally {
      setIsSubmitting(false);
    }
  };

  const handleForgotPassword = async (e) => {
    e.preventDefault();
    setForgotError(null);
    setForgotSuccess(null);

    if (!forgotEmail.trim() || !forgotEmail.includes('@')) {
      setForgotError('Por favor ingresa un correo electrónico válido.');
      return;
    }

    setForgotSubmitting(true);

    try {
      const result = await resetPassword(forgotEmail);

      if (result.success) {
        setForgotSuccess(
          result.message ||
          'Se ha enviado un enlace de recuperación a tu correo.'
        );

        setTimeout(() => {
          setShowForgotModal(false);
          setForgotSuccess(null);
          setForgotEmail('');
        }, 3000);

        return;
      }

      setForgotError(result.error);
    } catch {
      setForgotError('No se pudo procesar la solicitud de recuperación.');
    } finally {
      setForgotSubmitting(false);
    }
  };

  return (
    <div className="min-h-screen relative overflow-hidden bg-[#F7F8FC] flex flex-col justify-center py-10 px-4 sm:px-6 lg:px-8 font-sans">
      {/* Franja superior y acentos institucionales discretos */}
      <div
        aria-hidden="true"
        className="fixed top-0 inset-x-0 h-1.5 bg-gradient-to-r from-[#070B75] via-[#1C22CF] to-[#070B75] z-20"
      />
      <div
        aria-hidden="true"
        className="pointer-events-none absolute -top-32 left-1/2 -translate-x-1/2 w-[560px] h-[260px] rounded-full bg-[#1C22CF]/[0.06] blur-3xl"
      />

      <LoginBrandHeader />

      <div className="relative z-10 mt-7 sm:mx-auto sm:w-full sm:max-w-md">
        <div className="bg-[#FFFFFF] py-8 px-6 shadow-md border border-[#D9DEEA] border-t-4 border-t-[#1C22CF] rounded-2xl sm:px-10">
          <LoginCardHeader mode={mode} switchMode={switchMode} />

          <LoginNotice message={successNotice} type="success" />
          <LoginNotice message={globalError} type="error" />

          <LoginForm
            mode={mode}
            identifier={identifier}
            password={password}
            showPassword={showPassword}
            fieldErrors={fieldErrors}
            isSubmitting={isSubmitting}
            setIdentifier={setIdentifier}
            setPassword={setPassword}
            setShowPassword={setShowPassword}
            setFieldErrors={setFieldErrors}
            handleSubmit={handleSubmit}
          />

          <LoginFooterOptions
            mode={mode}
            switchMode={switchMode}
            setShowForgotModal={setShowForgotModal}
          />
        </div>

        <p className="mt-6 text-center text-xs text-[#6B7280]">
          CubiBook — Sistema Universitario de Reserva de Cubículos
        </p>
      </div>

      <ForgotPasswordModal
        showForgotModal={showForgotModal}
        forgotEmail={forgotEmail}
        forgotSubmitting={forgotSubmitting}
        forgotError={forgotError}
        forgotSuccess={forgotSuccess}
        setForgotEmail={setForgotEmail}
        setShowForgotModal={setShowForgotModal}
        setForgotError={setForgotError}
        setForgotSuccess={setForgotSuccess}
        handleForgotPassword={handleForgotPassword}
      />
    </div>
  );
}
