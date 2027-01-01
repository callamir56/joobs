// Death / unconscious overlay (small bottom UI, English).
window.addEventListener('message', function(event) {
    const data = event.data;
    if (!data || data.action !== 'deathOverlay') return;

    const overlay = document.getElementById('death-overlay');
    if (!overlay) return;

    if (!data.show) {
        overlay.classList.add('hidden');
        return;
    }

    overlay.classList.remove('hidden');

    const title = document.getElementById('death-title');
    const timer = document.getElementById('death-timer');
    const hint  = document.getElementById('death-hint');

    if (title) title.textContent = data.title || 'You are unconscious';
    if (timer) timer.textContent = data.timer || '';
    if (hint)  hint.textContent  = data.hint  || '';
});
