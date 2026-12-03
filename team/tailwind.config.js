// Tailwind settings for the team portal (same as the in-page config the
// claude.ai version used). Rebuild tailwind.css after changing class names:
//   npx tailwindcss@3.4.17 -c team/tailwind.config.js -i team/tailwind.src.css -o team/tailwind.css --minify
module.exports = {
  content: ['./team/index.html', './team/*.js'],
  theme: {
    extend: {
      colors: {
        crimson: '#C4121F',
        'crimson-dark': '#9E0E18',
        charcoal: '#3F3F42',
        obsidian: '#1C1C1F',
        alabaster: '#F7F6F4',
        'warm-border': '#E5E3DF',
        'muted-gray': '#6E6E73'
      },
      fontFamily: {
        serif: ['"Playfair Display"', 'Georgia', 'serif'],
        sans: ['Inter', 'system-ui', '-apple-system', 'sans-serif']
      }
    }
  }
};
