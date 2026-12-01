import { MemoryRouter } from 'react-router-dom';
/** @vitest-environment jsdom */

import React from 'react';
import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen, fireEvent, waitFor, act } from '@testing-library/react';
import '@testing-library/jest-dom/vitest';

const mocks = vi.hoisted(() => ({
  login: vi.fn(),
  logout: vi.fn(),
  resetPassword: vi.fn(),
  navigate: vi.fn(),
  location: {
    state: {},
  },
  auth: {
    isAuthenticated: false,
    role: null,
    loading: false,
  },
}));

vi.mock('../context/AuthContext', async () => {
  const actual = await vi.importActual('../context/AuthContext');
  return {
    ...actual,
    useAuth: () => ({
      login: mocks.login,
      logout: mocks.logout,
      resetPassword: mocks.resetPassword,
      isAuthenticated: mocks.auth.isAuthenticated,
      role: mocks.auth.role,
      loading: mocks.auth.loading,
    }),
  };
});

vi.mock('react-router-dom', async () => {
  const actual = await vi.importActual('react-router-dom');

  return {
    ...actual,
    useNavigate: () => mocks.navigate,
    useLocation: () => mocks.location,
    Navigate: ({ to }) => (
      <div data-testid="navigate-target">{to}</div>
    ),
  };
});

import LoginPage, {
  LOGIN_ROLE_MISMATCH_ADMIN_MSG,
  LOGIN_ROLE_MISMATCH_STUDENT_MSG,
  LOGIN_ROLE_UNRESOLVED_MSG,
} from './LoginPage';
import {
  AuthProvider,
  ROLE_MISMATCH_ADMIN_IN_STUDENT_MSG,
  ROLE_MISMATCH_STUDENT_IN_ADMIN_MSG,
  ROLE_UNRESOLVED_ERROR_MSG,
} from '../context/AuthContext';
import { supabase } from '../services/supabase';

describe('CubiBook - LoginPage', () => {
  beforeEach(() => {
    vi.clearAllMocks();

    mocks.auth.isAuthenticated = false;
    mocks.auth.role = null;
    mocks.auth.loading = false;

    mocks.location = {
      state: {},
    };

    mocks.login.mockReset();
    mocks.logout.mockReset();
    mocks.logout.mockResolvedValue(undefined);
    mocks.resetPassword.mockReset();
    mocks.navigate.mockReset();
  });

  it('debe renderizar el inicio de sesión de estudiante', () => {
    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    expect(screen.getByLabelText(/Contraseña/i, { selector: '#password' })).toBeInTheDocument();
    expect(screen.getByText('Reserva de cubículos de estudio')).toBeInTheDocument();
    expect(screen.getByLabelText(/Código de estudiante/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/Contraseña/i, { selector: '#password' })).toBeInTheDocument();
  });

  it('debe mostrar errores si se intenta iniciar sesión vacío', async () => {
    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(
      screen.getByRole('button', { name: /^Iniciar sesión$/i })
    );

    expect(
      await screen.findByText('El código de estudiante es obligatorio.')
    ).toBeInTheDocument();

    expect(
      screen.getByText('Ingresa tu contraseña.')
    ).toBeInTheDocument();

    expect(mocks.login).not.toHaveBeenCalled();
  });

  it('debe permitir mostrar y ocultar la contraseña', () => {
    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    const password = screen.getByLabelText(/Contraseña/i, { selector: '#password' });

    expect(password).toHaveAttribute('type', 'password');

    fireEvent.click(
      screen.getByRole('button', { name: /Mostrar contraseña/i })
    );

    expect(password).toHaveAttribute('type', 'text');

    fireEvent.click(
      screen.getByRole('button', { name: /Ocultar contraseña/i })
    );

    expect(password).toHaveAttribute('type', 'password');
  });

  it('debe iniciar sesión como estudiante correctamente', async () => {
    mocks.login.mockResolvedValue({
      success: true,
      role: 'estudiante',
    });

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.change(
      screen.getByLabelText(/Código de estudiante/i),
      { target: { value: 'SMSS010124' } }
    );

    fireEvent.change(
      screen.getByLabelText(/Contraseña/i, { selector: '#password' }),
      { target: { value: '12345678' } }
    );

    fireEvent.click(
      screen.getByRole('button', { name: /^Iniciar sesión$/i })
    );

    await waitFor(() => {
      expect(mocks.login).toHaveBeenCalledWith(
        'SMSS010124',
        '12345678',
        'student'
      );

      expect(mocks.navigate).toHaveBeenCalledWith(
        '/',
        { replace: true }
      );
    });
  });

  it('debe mostrar error cuando las credenciales son incorrectas', async () => {
    mocks.login.mockResolvedValue({
      success: false,
      error: 'Usuario o contraseña incorrectos.',
    });

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.change(
      screen.getByLabelText(/Código de estudiante/i),
      { target: { value: 'SMSS010124' } }
    );

    fireEvent.change(
      screen.getByLabelText(/Contraseña/i, { selector: '#password' }),
      { target: { value: 'incorrecta' } }
    );

    fireEvent.click(
      screen.getByRole('button', { name: /^Iniciar sesión$/i })
    );

    expect(
      await screen.findByText('Usuario o contraseña incorrectos.')
    ).toBeInTheDocument();

    expect(mocks.navigate).not.toHaveBeenCalled();
  });

  it('debe manejar una excepción durante el login', async () => {
    mocks.login.mockRejectedValue(new Error('Error de conexión'));

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.change(
      screen.getByLabelText(/Código de estudiante/i),
      { target: { value: 'SMSS010124' } }
    );

    fireEvent.change(
      screen.getByLabelText(/Contraseña/i, { selector: '#password' }),
      { target: { value: '12345678' } }
    );

    fireEvent.click(
      screen.getByRole('button', { name: /^Iniciar sesión$/i })
    );

    expect(
      await screen.findByText('Usuario o contraseña incorrectos.')
    ).toBeInTheDocument();
  });

  it('debe cambiar al modo administrativo', () => {
    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(
      screen.getByRole('button', {
        name: /Acceso \/ registro administrativo/i,
      })
    );

    expect(
      screen.getByLabelText(/Correo de administrador/i)
    ).toBeInTheDocument();

    expect(
      screen.getByText('Acceso Administrativo')
    ).toBeInTheDocument();

    expect(
      screen.getByText('Volver a acceso de estudiante')
    ).toBeInTheDocument();
  });

  it('debe mostrar error de correo en modo administrativo', async () => {
    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(
      screen.getByRole('button', {
        name: /Acceso \/ registro administrativo/i,
      })
    );

    fireEvent.click(
      screen.getByRole('button', {
        name: /Iniciar sesión como administrador/i,
      })
    );

    expect(
      await screen.findByText(
        'Ingresa tu correo institucional de administrador.'
      )
    ).toBeInTheDocument();

    expect(
      screen.getByText('Ingresa tu contraseña.')
    ).toBeInTheDocument();
  });

  it('debe iniciar sesión correctamente como administrador', async () => {
    mocks.login.mockResolvedValue({
      success: true,
      role: 'administrador',
    });

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(
      screen.getByRole('button', {
        name: /Acceso \/ registro administrativo/i,
      })
    );

    fireEvent.change(
      screen.getByLabelText(/Correo de administrador/i),
      { target: { value: 'admin@ugb.edu.sv' } }
    );

    fireEvent.change(
      screen.getByLabelText(/Contraseña/i, { selector: '#password' }),
      { target: { value: 'admin123' } }
    );

    fireEvent.click(
      screen.getByRole('button', {
        name: /Iniciar sesión como administrador/i,
      })
    );

    await waitFor(() => {
      expect(mocks.login).toHaveBeenCalledWith(
        'admin@ugb.edu.sv',
        'admin123',
        'admin'
      );

      expect(mocks.navigate).toHaveBeenCalledWith(
        '/admin',
        { replace: true }
      );
    });
  });

  it('debe abrir el modal de recuperación de contraseña', () => {
    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(
      screen.getByRole('button', {
        name: /¿Olvidaste tu contraseña\?/i,
      })
    );

    expect(
      screen.getByText('Recuperar contraseña')
    ).toBeInTheDocument();

    expect(
      screen.getByLabelText(/Correo institucional/i)
    ).toBeInTheDocument();
  });

  it('debe validar el correo de recuperación', async () => {
    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(
      screen.getByRole('button', {
        name: /¿Olvidaste tu contraseña\?/i,
      })
    );

    fireEvent.change(
      screen.getByLabelText(/Correo institucional/i),
      { target: { value: 'correo-invalido' } }
    );

    const enviarButton = screen.getByRole('button', {
      name: /Enviar enlace/i,
    });

    fireEvent.submit(enviarButton.closest('form'));

    expect(
      await screen.findByText(
        'Por favor ingresa un correo electrónico válido.'
      )
    ).toBeInTheDocument();

    expect(mocks.resetPassword).not.toHaveBeenCalled();
  });
it('debe cerrar el modal de recuperación', () => {
    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(
      screen.getByRole('button', {
        name: /¿Olvidaste tu contraseña\?/i,
      })
    );

    expect(
      screen.getByText('Recuperar contraseña')
    ).toBeInTheDocument();

    fireEvent.click(
      screen.getByRole('button', { name: /Cancelar/i })
    );

    expect(
      screen.queryByText('Recuperar contraseña')
    ).not.toBeInTheDocument();
  });

  it('debe procesar correctamente la recuperación de contraseña', async () => {
    mocks.resetPassword.mockResolvedValue({
      success: true,
      message: 'Se ha enviado un enlace de recuperación a tu correo.',
    });

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(
      screen.getByRole('button', {
        name: /¿Olvidaste tu contraseña\?/i,
      })
    );

    fireEvent.change(
      screen.getByLabelText(/Correo institucional/i),
      { target: { value: 'estudiante@ugb.edu.sv' } }
    );

    fireEvent.click(
      screen.getByRole('button', {
        name: /Enviar enlace/i,
      })
    );

    await waitFor(() => {
      expect(mocks.resetPassword).toHaveBeenCalledWith(
        'estudiante@ugb.edu.sv'
      );

      expect(
        screen.getByText(
          'Se ha enviado un enlace de recuperación a tu correo.'
        )
      ).toBeInTheDocument();
    });
  });

  it('debe mostrar error si falla la recuperación de contraseña', async () => {
    mocks.resetPassword.mockResolvedValue({
      success: false,
      error: 'No existe una cuenta con ese correo.',
    });

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(
      screen.getByRole('button', {
        name: /¿Olvidaste tu contraseña\?/i,
      })
    );

    fireEvent.change(
      screen.getByLabelText(/Correo institucional/i),
      { target: { value: 'noexiste@ugb.edu.sv' } }
    );

    fireEvent.click(
      screen.getByRole('button', {
        name: /Enviar enlace/i,
      })
    );

    expect(
      await screen.findByText('No existe una cuenta con ese correo.')
    ).toBeInTheDocument();
  });

  it('debe manejar excepción durante recuperación de contraseña', async () => {
    mocks.resetPassword.mockRejectedValue(
      new Error('Error de conexión')
    );

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(
      screen.getByRole('button', {
        name: /¿Olvidaste tu contraseña\?/i,
      })
    );

    fireEvent.change(
      screen.getByLabelText(/Correo institucional/i),
      { target: { value: 'estudiante@ugb.edu.sv' } }
    );

    fireEvent.click(
      screen.getByRole('button', {
        name: /Enviar enlace/i,
      })
    );

    expect(
      await screen.findByText(
        'No se pudo procesar la solicitud de recuperación.'
      )
    ).toBeInTheDocument();
  });

  it('debe redirigir al administrador autenticado', () => {
    mocks.auth.isAuthenticated = true;
    mocks.auth.role = 'administrador';

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    expect(
      screen.getByTestId('navigate-target')
    ).toHaveTextContent('/admin');
  });

  it('debe redirigir al destino original del estudiante', () => {
    mocks.auth.isAuthenticated = true;
    mocks.auth.role = 'estudiante';

    mocks.location = {
      state: {
        from: {
          pathname: '/reservas',
        },
      },
    };

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    expect(
      screen.getByTestId('navigate-target')
    ).toHaveTextContent('/reservas');
  });

  it('no debe permitir redirigir un estudiante hacia una ruta administrativa', () => {
    mocks.auth.isAuthenticated = true;
    mocks.auth.role = 'estudiante';

    mocks.location = {
      state: {
        from: {
          pathname: '/admin/reservas',
        },
      },
    };

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    expect(
      screen.getByTestId('navigate-target')
    ).toHaveTextContent('/');
  });

  // === PRUEBAS OBLIGATORIAS DE COINCIDENCIA ESTRICTA DE ROL EN LOGIN ===

  it('rechaza cuenta administrativa desde la opción Estudiante, cierra la sesión y no redirige', async () => {
    mocks.login.mockResolvedValue({
      success: true,
      role: 'admin',
    });

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.change(screen.getByLabelText(/Código de estudiante/i), {
      target: { value: 'admin@ugb.edu.sv' },
    });
    fireEvent.change(screen.getByLabelText(/Contraseña/i, { selector: '#password' }), {
      target: { value: 'admin123' },
    });
    fireEvent.click(screen.getByRole('button', { name: /^Iniciar sesión$/i }));

    expect(await screen.findByText(LOGIN_ROLE_MISMATCH_ADMIN_MSG)).toBeInTheDocument();
    expect(mocks.logout).toHaveBeenCalledTimes(1);
    expect(mocks.navigate).not.toHaveBeenCalled();
  });

  it('rechaza cuenta estudiantil desde la opción Administrador, cierra la sesión y no redirige', async () => {
    mocks.login.mockResolvedValue({
      success: true,
      role: 'student',
    });

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.click(screen.getByTestId('login-mode-radio-admin'));
    fireEvent.change(screen.getByLabelText(/Correo de administrador/i), {
      target: { value: 'smss010124@ugb.edu.sv' },
    });
    fireEvent.change(screen.getByLabelText(/Contraseña/i, { selector: '#password' }), {
      target: { value: '12345678' },
    });
    fireEvent.click(screen.getByRole('button', { name: /Iniciar sesión como administrador/i }));

    expect(await screen.findByText(LOGIN_ROLE_MISMATCH_STUDENT_MSG)).toBeInTheDocument();
    expect(mocks.logout).toHaveBeenCalledTimes(1);
    expect(mocks.navigate).not.toHaveBeenCalled();
  });

  it('rechaza de forma segura roles desconocidos o no resueltos sin redirigir a ningún panel', async () => {
    mocks.login.mockResolvedValue({
      success: true,
      role: 'guest_unknown',
    });

    render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.change(screen.getByLabelText(/Código de estudiante/i), {
      target: { value: 'SMSS010124' },
    });
    fireEvent.change(screen.getByLabelText(/Contraseña/i, { selector: '#password' }), {
      target: { value: '12345678' },
    });
    fireEvent.click(screen.getByRole('button', { name: /^Iniciar sesión$/i }));

    expect(await screen.findByText(LOGIN_ROLE_UNRESOLVED_MSG)).toBeInTheDocument();
    expect(mocks.logout).toHaveBeenCalledTimes(1);
    expect(mocks.navigate).not.toHaveBeenCalled();

    // Si hay sesión con rol desconocido en el contexto, tampoco dispara <Navigate /> automático
    mocks.auth.isAuthenticated = true;
    mocks.auth.role = 'unknown_role';
    const { queryByTestId } = render(<MemoryRouter><LoginPage /></MemoryRouter>);
    expect(queryByTestId('navigate-target')).not.toBeInTheDocument();
  });

  it('evita redirecciones prematuras mientras login() está verificando el rol y permite iniciar sesión tras un intento incompatible', async () => {
    let resolvePendingLogin;
    mocks.login.mockImplementationOnce(
      () =>
        new Promise((resolve) => {
          resolvePendingLogin = resolve;
        })
    );

    const { rerender } = render(<MemoryRouter><LoginPage /></MemoryRouter>);

    fireEvent.change(screen.getByLabelText(/Código de estudiante/i), {
      target: { value: 'admin@ugb.edu.sv' },
    });
    fireEvent.change(screen.getByLabelText(/Contraseña/i, { selector: '#password' }), {
      target: { value: 'admin123' },
    });
    fireEvent.click(screen.getByRole('button', { name: /^Iniciar sesión$/i }));

    // Aunque el estado externo cambiara transitoriamente durante la petición en vuelo, isSubmitting impide <Navigate /> prematuro
    mocks.auth.isAuthenticated = true;
    mocks.auth.role = 'admin';
    rerender(<MemoryRouter><LoginPage /></MemoryRouter>);
    expect(screen.queryByTestId('navigate-target')).not.toBeInTheDocument();
    expect(mocks.navigate).not.toHaveBeenCalled();

    // Se resuelve como incompatible (admin desde modo student) y la sesión se limpia
    mocks.auth.isAuthenticated = false;
    mocks.auth.role = null;
    resolvePendingLogin({
      success: false,
      code: 'role_mismatch',
      error: ROLE_MISMATCH_ADMIN_IN_STUDENT_MSG,
    });

    expect(await screen.findByText(ROLE_MISMATCH_ADMIN_IN_STUDENT_MSG)).toBeInTheDocument();
    expect(mocks.navigate).not.toHaveBeenCalled();

    // Ahora el usuario cambia a la opción correcta (Administrador) e inicia sesión exitosamente
    mocks.login.mockResolvedValueOnce({
      success: true,
      role: 'admin',
    });

    fireEvent.click(screen.getByTestId('login-mode-radio-admin'));
    fireEvent.change(screen.getByLabelText(/Correo de administrador/i), {
      target: { value: 'admin@ugb.edu.sv' },
    });
    fireEvent.change(screen.getByLabelText(/Contraseña/i, { selector: '#password' }), {
      target: { value: 'admin123' },
    });
    fireEvent.click(screen.getByRole('button', { name: /Iniciar sesión como administrador/i }));

    await waitFor(() => {
      expect(mocks.login).toHaveBeenLastCalledWith('admin@ugb.edu.sv', 'admin123', 'admin');
      expect(mocks.navigate).toHaveBeenCalledWith('/admin', { replace: true });
    });
  });

  it('AuthProvider invalida la sesión en Supabase (signOut) cuando el rol real en user_roles es incompatible o no resuelto', async () => {
    const actualAuthModule = await vi.importActual('../context/AuthContext');
    let capturedContext = null;

    function ContextConsumer() {
      capturedContext = actualAuthModule.useAuth();
      return <div data-testid="ctx-state">{capturedContext.isAuthenticated ? 'AUTH' : 'ANON'}</div>;
    }

    vi.spyOn(supabase.auth, 'getSession').mockResolvedValue({
      data: { session: null },
      error: null,
    });
    vi.spyOn(supabase.auth, 'onAuthStateChange').mockReturnValue({
      data: { subscription: { unsubscribe: vi.fn() } },
    });
    const signOutSpy = vi.spyOn(supabase.auth, 'signOut').mockResolvedValue({ error: null });

    let currentDbRole = { data: { role: 'admin' }, error: null };
    vi.spyOn(supabase.auth, 'signInWithPassword').mockResolvedValue({
      data: {
        user: { id: 'u-1', email: 'test@ugb.edu.sv' },
        session: { access_token: 'tok-1', user: { id: 'u-1' } },
      },
      error: null,
    });
    vi.spyOn(supabase, 'from').mockImplementation((table) => {
      if (table === 'user_roles') {
        return {
          select: () => ({
            eq: () => ({
              maybeSingle: async () => currentDbRole,
            }),
          }),
        };
      }
      return {
        select: () => ({
          eq: () => ({
            maybeSingle: async () => ({ data: null, error: null }),
          }),
        }),
      };
    });

    render(
      <AuthProvider>
        <ContextConsumer />
      </AuthProvider>
    );

    // 1. Admin intentando entrar desde opción student -> signOut y estado ANON
    let resAdminInStudent;
    await act(async () => {
      resAdminInStudent = await capturedContext.login('admin@ugb.edu.sv', 'secret', 'student');
    });
    expect(resAdminInStudent.success).toBe(false);
    expect(resAdminInStudent.code).toBe('role_mismatch');
    expect(resAdminInStudent.error).toBe(ROLE_MISMATCH_ADMIN_IN_STUDENT_MSG);
    expect(signOutSpy).toHaveBeenCalledTimes(1);
    expect(capturedContext.isAuthenticated).toBe(false);
    expect(capturedContext.role).toBeNull();

    // 2. Student intentando entrar desde opción admin -> signOut y estado ANON
    currentDbRole = { data: { role: 'student' }, error: null };
    let resStudentInAdmin;
    await act(async () => {
      resStudentInAdmin = await capturedContext.login('smss010124', 'secret', 'admin');
    });
    expect(resStudentInAdmin.success).toBe(false);
    expect(resStudentInAdmin.code).toBe('role_mismatch');
    expect(resStudentInAdmin.error).toBe(ROLE_MISMATCH_STUDENT_IN_ADMIN_MSG);
    expect(signOutSpy).toHaveBeenCalledTimes(2);
    expect(capturedContext.isAuthenticated).toBe(false);

    // 3. Rol desconocido o error de resolución en BD -> signOut y rechazo seguro
    currentDbRole = { data: { role: 'auditor_desconocido' }, error: null };
    let resUnknown;
    await act(async () => {
      resUnknown = await capturedContext.login('smss010124', 'secret', 'student');
    });
    expect(resUnknown.success).toBe(false);
    expect(resUnknown.code).toBe('unresolved_role');
    expect(resUnknown.error).toBe(ROLE_UNRESOLVED_ERROR_MSG);
    expect(signOutSpy).toHaveBeenCalledTimes(3);
    expect(capturedContext.isAuthenticated).toBe(false);

    // 4. Coincidencia válida posterior (student desde opción student) -> sesión autenticada
    currentDbRole = { data: { role: 'student' }, error: null };
    let resValid;
    await act(async () => {
      resValid = await capturedContext.login('smss010124', 'secret', 'student');
    });
    expect(resValid.success).toBe(true);
    expect(resValid.role).toBe('student');
    await waitFor(() => {
      expect(capturedContext.isAuthenticated).toBe(true);
      expect(capturedContext.role).toBe('student');
    });

    vi.restoreAllMocks();
  });
});








