// @vitest-environment jsdom

import React from 'react';
import '@testing-library/jest-dom/vitest';
import {
    describe,
    it,
    expect,
    beforeEach,
    afterEach,
    vi,
} from 'vitest';

import {
    render,
    screen,
    fireEvent,
    waitFor,
    act,
} from '@testing-library/react';

import {
    MemoryRouter,
    Routes,
    Route,
    useLocation,
} from 'react-router-dom';

import RegisterPage from './RegisterPage';

const mocks = vi.hoisted(() => ({
    useAuth: vi.fn(),
    registerStudent: vi.fn(),
    registerAdmin: vi.fn(),
}));

vi.mock('../context/AuthContext', () => ({
    useAuth: mocks.useAuth,
}));

function LocationProbe() {
    const location = useLocation();

    return (
        <div data-testid="pathname">
            {location.pathname}
        </div>
    );
}

function renderPage(initialEntry = '/registro') {
    return render(
        <MemoryRouter initialEntries={[initialEntry]}>
            <Routes>
                <Route
                    path="*"
                    element={
                        <>
                            <RegisterPage />
                            <LocationProbe />
                        </>
                    }
                />
            </Routes>
        </MemoryRouter>
    );
}

function fillValidStudent() {
    fireEvent.change(
        screen.getByLabelText(/Código de estudiante/i),
        { target: { value: 'smss010124' } }
    );

    fireEvent.change(
        screen.getByLabelText(/Nombre completo/i),
        { target: { value: 'Juan Pérez' } }
    );

    fireEvent.change(
        screen.getByLabelText(/^Contraseña/i),
        { target: { value: '123456' } }
    );

    fireEvent.change(
        screen.getByLabelText(/Confirmar contraseña/i),
        { target: { value: '123456' } }
    );
}

function fillValidAdmin() {
    fireEvent.change(
        screen.getByLabelText(/Nombre completo/i),
        { target: { value: 'Administrador CubiBook' } }
    );

    fireEvent.change(
        screen.getByLabelText(/Correo institucional/i),
        { target: { value: 'admin@ugb.edu.sv' } }
    );

    fireEvent.change(
        screen.getByLabelText(/^Contraseña/i),
        { target: { value: 'admin123' } }
    );

    fireEvent.change(
        screen.getByLabelText(/Confirmar contraseña/i),
        { target: { value: 'admin123' } }
    );

    fireEvent.change(
        screen.getByLabelText(/Código de autorización administrativa/i),
        { target: { value: 'biblioteca2026' } }
    );
}

describe('CubiBook - RegisterPage', () => {
    beforeEach(() => {
        vi.clearAllMocks();

        mocks.useAuth.mockReturnValue({
            registerStudent: mocks.registerStudent,
            registerAdmin: mocks.registerAdmin,
            isAuthenticated: false,
            loading: false,
        });
    });

    afterEach(() => {
        vi.useRealTimers();
    });

    it('debe renderizar correctamente el registro de estudiante', () => {
        renderPage();
        expect(
            screen.getByRole('heading', { name: /Cubi\s*Book/i })
        ).toBeInTheDocument();
        expect(
            screen.getByText('Reserva de cubículos de estudio')
        ).toBeInTheDocument();

        expect(
            screen.getByText('Crear cuenta de estudiante')
        ).toBeInTheDocument();

        expect(
            screen.getByLabelText(/Código de estudiante/i)
        ).toBeInTheDocument();

        expect(
            screen.getByLabelText(/Correo institucional/i)
        ).toBeInTheDocument();

        expect(
            screen.getByLabelText(/^Contraseña/i)
        ).toBeInTheDocument();

        expect(
            screen.getByLabelText(/Confirmar contraseña/i)
        ).toBeInTheDocument();
    });

    it('debe convertir el código a mayúsculas, eliminar espacios y autocompletar el correo', () => {
        renderPage();

        const codigo = screen.getByLabelText(/Código de estudiante/i);
        const email = screen.getByLabelText(/Correo institucional/i);

        fireEvent.change(codigo, {
            target: { value: ' smss 010124 ' },
        });

        expect(codigo).toHaveValue('SMSS010124');
        expect(email).toHaveValue('smss010124@ugb.edu.sv');
    });

    it('debe conservar el correo cuando el usuario lo modifica manualmente', () => {
        renderPage();

        const codigo = screen.getByLabelText(/Código de estudiante/i);
        const email = screen.getByLabelText(/Correo institucional/i);

        fireEvent.change(codigo, {
            target: { value: 'SMSS010124' },
        });

        fireEvent.change(email, {
            target: { value: 'persona@ugb.edu.sv' },
        });

        fireEvent.change(codigo, {
            target: { value: 'SMSS999999' },
        });

        expect(email).toHaveValue('persona@ugb.edu.sv');
    });

    it('debe mostrar y ocultar la contraseña', () => {
        renderPage();

        const password = screen.getByLabelText(/^Contraseña/i);

        expect(password).toHaveAttribute('type', 'password');

        const toggleButtons = screen.getAllByRole('button', {
            name: /Mostrar contraseña/i,
        });

        fireEvent.click(toggleButtons[0]);

        expect(password).toHaveAttribute('type', 'text');

        fireEvent.click(
            screen.getByRole('button', {
                name: /Ocultar contraseña/i,
            })
        );

        expect(password).toHaveAttribute('type', 'password');
    });

    it('debe mostrar y ocultar la confirmación de contraseña', () => {
        renderPage();

        const confirmPassword = screen.getByLabelText(
            /Confirmar contraseña/i
        );

        expect(confirmPassword).toHaveAttribute('type', 'password');

        const toggleButtons = screen.getAllByRole('button', {
            name: /Mostrar contraseña/i,
        });

        fireEvent.click(toggleButtons[0]);

        // El primer botón corresponde a la contraseña principal.
        expect(
            screen.getByLabelText(/^Contraseña/i)
        ).toHaveAttribute('type', 'text');

        // Alternamos específicamente la confirmación usando el segundo botón.
        fireEvent.click(toggleButtons[1]);

        expect(confirmPassword).toHaveAttribute('type', 'text');

        const hideButtons = screen.getAllByRole('button', {
            name: /Ocultar contraseña/i,
        });

        fireEvent.click(hideButtons[hideButtons.length - 1]);

        expect(confirmPassword).toHaveAttribute('type', 'password');
    });

    it('debe mostrar todos los errores si se intenta registrar un estudiante vacío', () => {
        renderPage();

        fireEvent.click(
            screen.getByRole('button', {
                name: /^Crear cuenta$/i,
            })
        );

        expect(
            screen.getByText('El código de estudiante es obligatorio.')
        ).toBeInTheDocument();

        expect(
            screen.getByText('El correo institucional es obligatorio.')
        ).toBeInTheDocument();

        expect(
            screen.getByText('El nombre completo es obligatorio.')
        ).toBeInTheDocument();

        expect(
            screen.getByText('La contraseña es obligatoria.')
        ).toBeInTheDocument();

        expect(
            screen.getByText('Por favor confirma tu contraseña.')
        ).toBeInTheDocument();

        expect(mocks.registerStudent).not.toHaveBeenCalled();
    });

    it('debe limpiar los errores del código y correo al comenzar a escribir', () => {
        renderPage();

        fireEvent.click(
            screen.getByRole('button', {
                name: /^Crear cuenta$/i,
            })
        );

        expect(
            screen.getByText('El código de estudiante es obligatorio.')
        ).toBeInTheDocument();

        fireEvent.change(
            screen.getByLabelText(/Código de estudiante/i),
            { target: { value: 'SMSS010124' } }
        );

        expect(
            screen.queryByText('El código de estudiante es obligatorio.')
        ).not.toBeInTheDocument();

        expect(
            screen.queryByText('El correo institucional es obligatorio.')
        ).not.toBeInTheDocument();
    });

    it('debe validar un correo institucional con formato incorrecto', () => {
        renderPage();

        fireEvent.change(
            screen.getByLabelText(/Código de estudiante/i),
            { target: { value: 'SMSS010124' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Correo institucional/i),
            { target: { value: 'correo-invalido' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Nombre completo/i),
            { target: { value: 'Juan Pérez' } }
        );

        fireEvent.change(
            screen.getByLabelText(/^Contraseña/i),
            { target: { value: '123456' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Confirmar contraseña/i),
            { target: { value: '123456' } }
        );

        fireEvent.click(
            screen.getByRole('button', {
                name: /^Crear cuenta$/i,
            })
        );

        expect(
            screen.getByText(
                'El correo institucional no tiene un formato válido.'
            )
        ).toBeInTheDocument();

        expect(mocks.registerStudent).not.toHaveBeenCalled();
    });

    it('debe validar que el correo corresponda al código de estudiante', () => {
        renderPage();

        fireEvent.change(
            screen.getByLabelText(/Código de estudiante/i),
            { target: { value: 'SMSS010124' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Correo institucional/i),
            { target: { value: 'otro@ugb.edu.sv' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Nombre completo/i),
            { target: { value: 'Juan Pérez' } }
        );

        fireEvent.change(
            screen.getByLabelText(/^Contraseña/i),
            { target: { value: '123456' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Confirmar contraseña/i),
            { target: { value: '123456' } }
        );

        fireEvent.click(
            screen.getByRole('button', {
                name: /^Crear cuenta$/i,
            })
        );

        expect(
            screen.getByText(
                'El correo debe corresponder al código de estudiante (SMSS010124@ugb.edu.sv).'
            )
        ).toBeInTheDocument();
    });

    it('debe validar una contraseña menor de 6 caracteres', () => {
        renderPage();

        fireEvent.change(
            screen.getByLabelText(/Código de estudiante/i),
            { target: { value: 'SMSS010124' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Nombre completo/i),
            { target: { value: 'Juan Pérez' } }
        );

        fireEvent.change(
            screen.getByLabelText(/^Contraseña/i),
            { target: { value: '12345' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Confirmar contraseña/i),
            { target: { value: '12345' } }
        );

        fireEvent.click(
            screen.getByRole('button', {
                name: /^Crear cuenta$/i,
            })
        );

        expect(
            screen.getByText(
                'La contraseña debe tener al menos 6 caracteres.'
            )
        ).toBeInTheDocument();
    });

    it('debe validar que las contraseñas coincidan', () => {
        renderPage();

        fireEvent.change(
            screen.getByLabelText(/Código de estudiante/i),
            { target: { value: 'SMSS010124' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Nombre completo/i),
            { target: { value: 'Juan Pérez' } }
        );

        fireEvent.change(
            screen.getByLabelText(/^Contraseña/i),
            { target: { value: '123456' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Confirmar contraseña/i),
            { target: { value: '654321' } }
        );

        fireEvent.click(
            screen.getByRole('button', {
                name: /^Crear cuenta$/i,
            })
        );

        expect(
            screen.getByText('Las contraseñas no coinciden.')
        ).toBeInTheDocument();
    });

    it('debe mostrar un error de campo devuelto por registerStudent', async () => {
        mocks.registerStudent.mockResolvedValue({
            success: false,
            field: 'email',
            error: 'Este correo ya está registrado.',
        });

        renderPage();
        fillValidStudent();

        fireEvent.click(
            screen.getByRole('button', {
                name: /^Crear cuenta$/i,
            })
        );

        expect(
            await screen.findByText('Este correo ya está registrado.')
        ).toBeInTheDocument();
    });

    it('debe mostrar un error global devuelto por registerStudent', async () => {
        mocks.registerStudent.mockResolvedValue({
            success: false,
            error: 'No se pudo crear la cuenta.',
        });

        renderPage();
        fillValidStudent();

        fireEvent.click(
            screen.getByRole('button', {
                name: /^Crear cuenta$/i,
            })
        );

        expect(
            await screen.findByText('No se pudo crear la cuenta.')
        ).toBeInTheDocument();
    });

    it('debe manejar una excepción durante el registro de estudiante', async () => {
        mocks.registerStudent.mockRejectedValue(
            new Error('Error de conexión')
        );

        renderPage();
        fillValidStudent();

        fireEvent.click(
            screen.getByRole('button', {
                name: /^Crear cuenta$/i,
            })
        );

        expect(
            await screen.findByText(
                'Ocurrió un error inesperado al procesar el registro.'
            )
        ).toBeInTheDocument();
    });

    it('debe registrar correctamente un estudiante y redirigir al login', async () => {
        mocks.registerStudent.mockResolvedValue({
            success: true,
            message: 'La cuenta fue creada correctamente.',
        });

        renderPage();
        fillValidStudent();

        fireEvent.click(
            screen.getByRole('button', {
                name: /^Crear cuenta$/i,
            })
        );

        expect(
            await screen.findByText('La cuenta fue creada correctamente.')
        ).toBeInTheDocument();

        expect(mocks.registerStudent).toHaveBeenCalledWith({
            codigo: 'SMSS010124',
            nombre: 'Juan Pérez',
            email: 'smss010124@ugb.edu.sv',
            password: '123456',
            confirmPassword: '123456',
        });

        await waitFor(() => {
            expect(screen.getByTestId('pathname')).toHaveTextContent('/login');
        }, { timeout: 3000 });
    });

    it('debe cambiar del registro de estudiante al registro administrativo', () => {
        renderPage();

        fireEvent.change(
            screen.getByLabelText(/^Contraseña/i),
            { target: { value: '123456' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Confirmar contraseña/i),
            { target: { value: '123456' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Código de estudiante/i),
            { target: { value: 'SMSS010124' } }
        );

        fireEvent.click(
            screen.getByRole('button', {
                name: /Registrar administrador/i,
            })
        );

        expect(
            screen.getByText('Registrar Administrador')
        ).toBeInTheDocument();

        expect(
            screen.getByLabelText(/Código de autorización administrativa/i)
        ).toBeInTheDocument();

        expect(
            screen.getByLabelText(/^Contraseña/i)
        ).toHaveValue('');

        expect(
            screen.getByLabelText(/Confirmar contraseña/i)
        ).toHaveValue('');
    });

    it('debe permitir volver del registro administrativo al de estudiante', () => {
        renderPage({
            pathname: '/registro',
            state: { prefillMode: 'admin' },
        });

        expect(
            screen.getByText('Registrar Administrador')
        ).toBeInTheDocument();

        fireEvent.click(
            screen.getByRole('button', {
                name: /Volver al registro de estudiante/i,
            })
        );

        expect(
            screen.getByText('Crear cuenta de estudiante')
        ).toBeInTheDocument();

        expect(
            screen.queryByLabelText(
                /Código de autorización administrativa/i
            )
        ).not.toBeInTheDocument();
    });

    it('debe mostrar todos los errores del formulario administrativo vacío', () => {
        renderPage({
            pathname: '/registro',
            state: { prefillMode: 'admin' },
        });

        fireEvent.click(
            screen.getByRole('button', {
                name: /Registrar administrador/i,
            })
        );

        expect(
            screen.getByText('El nombre completo es obligatorio.')
        ).toBeInTheDocument();

        expect(
            screen.getByText('El correo institucional es obligatorio.')
        ).toBeInTheDocument();

        expect(
            screen.getByText('La contraseña es obligatoria.')
        ).toBeInTheDocument();

        expect(
            screen.getByText('Por favor confirma tu contraseña.')
        ).toBeInTheDocument();

        expect(
            screen.getByText(
                'El código de autorización es obligatorio.'
            )
        ).toBeInTheDocument();

        expect(mocks.registerAdmin).not.toHaveBeenCalled();
    });

    it('debe validar un correo administrativo incorrecto', () => {
        renderPage({
            pathname: '/registro',
            state: { prefillMode: 'admin' },
        });

        fireEvent.change(
            screen.getByLabelText(/Nombre completo/i),
            { target: { value: 'Administrador' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Correo institucional/i),
            { target: { value: 'correo-invalido' } }
        );

        fireEvent.change(
            screen.getByLabelText(/^Contraseña/i),
            { target: { value: 'admin123' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Confirmar contraseña/i),
            { target: { value: 'admin123' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Código de autorización administrativa/i),
            { target: { value: 'biblioteca2026' } }
        );

        fireEvent.click(
            screen.getByRole('button', {
                name: /Registrar administrador/i,
            })
        );

        expect(
            screen.getByText(
                'Ingresa un correo institucional válido.'
            )
        ).toBeInTheDocument();
    });

    it('debe mostrar y ocultar el código administrativo', () => {
        renderPage({
            pathname: '/registro',
            state: { prefillMode: 'admin' },
        });

        const code = screen.getByLabelText(
            /Código de autorización administrativa/i
        );

        expect(code).toHaveAttribute('type', 'password');

        fireEvent.click(
            screen.getByRole('button', {
                name: /Mostrar código/i,
            })
        );

        expect(code).toHaveAttribute('type', 'text');

        fireEvent.click(
            screen.getByRole('button', {
                name: /Ocultar código/i,
            })
        );

        expect(code).toHaveAttribute('type', 'password');
    });

    it('debe validar contraseña administrativa corta y confirmación diferente', () => {
        renderPage({
            pathname: '/registro',
            state: { prefillMode: 'admin' },
        });

        fireEvent.change(
            screen.getByLabelText(/Nombre completo/i),
            { target: { value: 'Administrador' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Correo institucional/i),
            { target: { value: 'admin@ugb.edu.sv' } }
        );

        fireEvent.change(
            screen.getByLabelText(/^Contraseña/i),
            { target: { value: '12345' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Confirmar contraseña/i),
            { target: { value: '54321' } }
        );

        fireEvent.change(
            screen.getByLabelText(/Código de autorización administrativa/i),
            { target: { value: 'biblioteca2026' } }
        );

        fireEvent.click(
            screen.getByRole('button', {
                name: /Registrar administrador/i,
            })
        );

        expect(
            screen.getByText(
                'La contraseña debe tener al menos 6 caracteres.'
            )
        ).toBeInTheDocument();

        expect(
            screen.getByText('Las contraseñas no coinciden.')
        ).toBeInTheDocument();
    });

    it('debe mostrar un error de campo devuelto por registerAdmin', async () => {
        mocks.registerAdmin.mockResolvedValue({
            success: false,
            field: 'adminInviteCode',
            error: 'Código de autorización incorrecto.',
        });

        renderPage({
            pathname: '/registro',
            state: { prefillMode: 'admin' },
        });

        fillValidAdmin();

        fireEvent.click(
            screen.getByRole('button', {
                name: /Registrar administrador/i,
            })
        );

        expect(
            await screen.findByText(
                'Código de autorización incorrecto.'
            )
        ).toBeInTheDocument();
    });

    it('debe mostrar un error global devuelto por registerAdmin', async () => {
        mocks.registerAdmin.mockResolvedValue({
            success: false,
            error: 'No se pudo crear el administrador.',
        });

        renderPage({
            pathname: '/registro',
            state: { prefillMode: 'admin' },
        });

        fillValidAdmin();

        fireEvent.click(
            screen.getByRole('button', {
                name: /Registrar administrador/i,
            })
        );

        expect(
            await screen.findByText(
                'No se pudo crear el administrador.'
            )
        ).toBeInTheDocument();
    });

    it('debe manejar una excepción durante el registro administrativo', async () => {
        mocks.registerAdmin.mockRejectedValue(
            new Error('Error de conexión')
        );

        renderPage({
            pathname: '/registro',
            state: { prefillMode: 'admin' },
        });

        fillValidAdmin();

        fireEvent.click(
            screen.getByRole('button', {
                name: /Registrar administrador/i,
            })
        );

        expect(
            await screen.findByText(
                'Ocurrió un error al procesar el registro administrativo.'
            )
        ).toBeInTheDocument();
    });

    it('debe registrar correctamente un administrador y redirigir al login', async () => {
        mocks.registerAdmin.mockResolvedValue({
            success: true,
            message:
                'Cuenta de administrador creada y autorizada correctamente.',
        });

        renderPage({
            pathname: '/registro',
            state: { prefillMode: 'admin' },
        });

        fillValidAdmin();

        fireEvent.click(
            screen.getByRole('button', {
                name: /Registrar administrador/i,
            })
        );

        expect(
            await screen.findByText(
                'Cuenta de administrador creada y autorizada correctamente.'
            )
        ).toBeInTheDocument();

        expect(mocks.registerAdmin).toHaveBeenCalledWith({
            nombre: 'Administrador CubiBook',
            email: 'admin@ugb.edu.sv',
            password: 'admin123',
            confirmPassword: 'admin123',
            adminInviteCode: 'biblioteca2026',
        });

        await waitFor(() => {
            expect(screen.getByTestId('pathname')).toHaveTextContent('/login');
        }, { timeout: 3000 });
    });

    it('debe redirigir al inicio si el usuario ya está autenticado', async () => {
        mocks.useAuth.mockReturnValue({
            registerStudent: mocks.registerStudent,
            registerAdmin: mocks.registerAdmin,
            isAuthenticated: true,
            loading: false,
        });

        renderPage();

        await waitFor(() => {
            expect(screen.getByTestId('pathname')).toHaveTextContent('/');
        });
    });
});