/** @type {import('tailwindcss').Config} */
export default {
  content: [
    "./index.html",
    "./src/**/*.{js,ts,jsx,tsx}",
  ],
  theme: {
    extend: {
      colors: {
        cubibook: {
          navy: '#070B75',
          'navy-dark': '#050859',
          'navy-light': '#1C22CF',
          'navy-hover': '#161BB0',
          blue: '#1C22CF',
          accent: '#1C22CF',
          surface: '#F7F8FC',
          muted: '#6B7280',
          border: '#D9DEEA',
        },
        admin: {
          structural: '#070B75',
          primary: '#1C22CF',
          'primary-hover': '#161BB0',
          bg: '#F7F8FC',
          'bg-secondary': '#EEF1F8',
          card: '#FFFFFF',
          'card-border': '#E2E6F0',
          border: '#D9DEEA',
          'table-header': '#F3F5FA',
          text: '#1F2937',
          muted: '#6B7280',
          'nav-text': '#DDE2FF',
          'nav-icon': '#BFC7FF',
          success: '#16A34A',
          warning: '#D97706',
          danger: '#DC2626',
          info: '#2563EB',
        },
      },
      fontFamily: {
        sans: ['Inter', 'system-ui', '-apple-system', 'BlinkMacSystemFont', 'Segoe UI', 'Roboto', 'sans-serif'],
      }
    },
  },
  plugins: [],
}
