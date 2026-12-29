(() => {
    const $ = (s) => document.querySelector(s);
    const app = $('#app');
    const trayEl = $('#trayItems');
    const grillEl = $('#grill');
    const plateEl = $('#plateItems');
    const plateBox = $('#plate');
    const spatula = $('#spatula');
    const statsEl = $('#stats');
    const titleEl = $('#title');
    const banner = $('#banner');

    const RAW = [217, 103, 122];
    const COOK = [138, 84, 50];
    const BURNT = [26, 19, 15];

    let G = null;       // estado del juego
    let drag = null;    // arrastre de hamburguesa (bandeja -> parrilla, parrilla -> plato)
    let gesture = null; // gesto de dar la vuelta con la espátula
    let raf = null;
    const mouse = { x: window.innerWidth / 2, y: window.innerHeight / 2 };

    const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
    const lerp = (a, b, t) => a + (b - a) * t;
    const mix = (c1, c2, t) => c1.map((v, i) => Math.round(lerp(v, c2[i], t)));

    function post(name, data) {
        return fetch(`https://${GetParentResourceName()}/${name}`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json; charset=UTF-8' },
            body: JSON.stringify(data || {}),
        }).catch(() => {});
    }

    // Color de la carne según el % de cocción (0 = cruda, flipFrom = hecha, 1 = quemada)
    function colorFor(p) {
        const f = G.flipFrom;
        const c = p < f ? mix(RAW, COOK, p / f) : mix(COOK, BURNT, (p - f) / (1 - f));
        return `rgb(${c.join(',')})`;
    }

    // ---------- Hamburguesas ----------
    function paintEl(el, topP, p) {
        const patty = el.firstChild;
        patty.style.setProperty('--top', colorFor(topP)); // cara de arriba
        patty.style.setProperty('--rim', colorFor(p));    // borde = lo que se está haciendo abajo
    }

    function makeBurger(topP, p) {
        const el = document.createElement('div');
        el.className = 'burger';
        el.innerHTML = '<div class="patty"></div>';
        paintEl(el, topP, p);
        return el;
    }

    function paint(b) {
        paintEl(b.el, b.topP, b.p);
        if (drag && drag.b === b) paintEl(drag.ghost, b.topP, b.p);
    }

    // ---------- Textos flotantes ----------
    function popAt(elem, text, color, big) {
        const r = elem.getBoundingClientRect();
        const d = document.createElement('div');
        d.className = 'pop' + (big ? ' big' : '');
        d.textContent = text;
        d.style.color = color;
        d.style.left = (r.left + r.width / 2) + 'px';
        d.style.top = (r.top + r.height / 3) + 'px';
        document.body.appendChild(d);
        setTimeout(() => d.remove(), 1700);
    }

    function updateStats() {
        statsEl.textContent = `Hechas ${G.plated}/${G.total}  ·  Quemadas ${G.burnt}`;
    }

    // ---------- Montaje ----------
    function buildSlots(n) {
        grillEl.innerHTML = '';
        G.slots = [];
        for (let i = 0; i < n; i++) {
            const el = document.createElement('div');
            el.className = 'slot';
            el.innerHTML = '<div class="cell"></div><div class="bar"><div class="mark"></div></div><div class="side"></div>';
            grillEl.appendChild(el);
            G.slots.push({
                el,
                cell: el.querySelector('.cell'),
                mark: el.querySelector('.mark'),
                sideLbl: el.querySelector('.side'),
                burger: null,
            });
        }
    }

    function start(d) {
        cleanupFloating();
        G = {
            total: d.burgers,
            trayLeft: d.burgers,
            plated: 0,
            burnt: 0,
            sideTime: d.sideTime,
            flipFrom: d.flipFrom / 100,
            slots: [],
            over: false,
            finished: false,
        };
        G.warn = G.flipFrom + (1 - G.flipFrom) * 0.55;

        titleEl.textContent = d.label;
        grillEl.style.setProperty('--f', (G.flipFrom * 100) + '%');
        grillEl.style.setProperty('--w', (G.warn * 100) + '%');

        trayEl.innerHTML = '';
        plateEl.innerHTML = '';
        banner.classList.remove('show');
        buildSlots(d.slots || 3);

        for (let i = 0; i < d.burgers; i++) {
            const el = makeBurger(0, 0);
            el.classList.add('tray-burger');
            trayEl.appendChild(el);
        }

        updateStats();
        app.classList.add('show');
        spatula.style.transform = `translate(${mouse.x}px, ${mouse.y}px)`;
        cancelAnimationFrame(raf);
        raf = requestAnimationFrame(tick);
    }

    function cleanupFloating() {
        document.querySelectorAll('.burger.ghost, .pop').forEach((n) => n.remove());
        drag = null;
        gesture = null;
        spatula.classList.remove('hold');
        clearOver();
    }

    // ---------- Reglas ----------
    function place(slot) {
        const b = {
            side: 1,
            p: 0,
            topP: 0,
            sideStart: performance.now(),
            flipping: false,
            slot,
            el: makeBurger(0, 0),
        };
        slot.burger = b;
        slot.cell.appendChild(b.el);
        slot.el.classList.add('busy');
        slot.sideLbl.textContent = 'Lado 1 / 2';
    }

    function doFlip(b) {
        b.flipping = true;
        b.el.classList.add('flip');
        popAt(b.slot.el, '¡Vuelta!', '#7dff9a');

        setTimeout(() => {
            if (!b.slot || b.slot.burger !== b) return;
            b.topP = b.p;   // el lado que se hizo queda arriba
            b.side = 2;
            b.p = 0;
            paint(b);
            b.slot.sideLbl.textContent = 'Lado 2 / 2';
        }, 250);

        setTimeout(() => {
            b.el.classList.remove('flip');
            b.flipping = false;
            b.sideStart = performance.now();
        }, 520);
    }

    function attemptFlip(b) {
        if (b.flipping) return;
        if (b.side === 2) {
            popAt(b.slot.el, b.p >= G.flipFrom ? 'Llévala al plato' : 'Aún le falta', '#ffd27a');
            return;
        }
        if (b.p < G.flipFrom) {
            popAt(b.slot.el, 'Aún está cruda', '#ffd27a');
            return;
        }
        doFlip(b);
    }

    function burn(slot) {
        const b = slot.burger;
        slot.burger = null;
        slot.el.classList.remove('busy');
        slot.sideLbl.textContent = '';

        if (drag && drag.b === b) {
            drag.ghost.remove();
            drag = null;
            spatula.classList.remove('hold');
            clearOver();
        }
        if (gesture && gesture.b === b) {
            gesture = null;
            spatula.classList.remove('hold');
        }

        paintEl(b.el, b.topP, 1);
        b.el.firstChild.style.transform = '';
        b.el.classList.add('burnt-out');
        setTimeout(() => b.el.remove(), 900);
        popAt(slot.el, '¡Se ha quemado!', '#ff5a4a', true);

        G.burnt++;
        checkEnd();
    }

    function plate(b) {
        const s = b.slot;
        s.burger = null;
        s.el.classList.remove('busy');
        s.sideLbl.textContent = '';
        const topP = b.topP;
        const p = b.p;
        b.el.remove();

        const mini = makeBurger(topP, p);
        mini.classList.add('mini');
        plateEl.appendChild(mini);

        G.plated++;
        popAt(plateBox, '¡Perfecta!', '#7dff9a');
        checkEnd();
    }

    function checkEnd() {
        updateStats();
        if (G.plated + G.burnt < G.total) return;

        G.over = true;
        if (G.plated === G.total) banner.textContent = '¡Perfecto!';
        else if (G.plated > 0) banner.textContent = `¡Has cocinado ${G.plated}!`;
        else banner.textContent = 'Todo quemado...';
        banner.classList.add('show');
        setTimeout(finish, 1500);
    }

    function finish() {
        if (!G || G.finished) return;
        G.finished = true;
        G.over = true;
        cancelAnimationFrame(raf);
        cleanupFloating();
        post('finish', { cooked: G.plated });
    }

    // ---------- Bucle ----------
    function tick(now) {
        if (!G) return;
        for (const s of G.slots) {
            const b = s.burger;
            if (!b || b.flipping) continue;

            b.p = (now - b.sideStart) / G.sideTime;
            if (b.p >= 1) {
                burn(s);
                continue;
            }
            paint(b);
            s.mark.style.left = (b.p * 100) + '%';
            b.el.classList.toggle('warn', b.p >= G.warn);
        }
        raf = requestAnimationFrame(tick);
    }

    // ---------- Arrastrar y soltar ----------
    function placeGhost() {
        if (drag) drag.ghost.style.transform = `translate(${mouse.x - 48}px, ${mouse.y - 58}px)`;
    }

    function startDrag(kind, srcEl, b) {
        const ghost = makeBurger(b ? b.topP : 0, b ? b.p : 0);
        ghost.classList.add('ghost');
        document.body.appendChild(ghost);
        srcEl.classList.add('lifted');
        drag = { kind, srcEl, b, ghost };
        spatula.classList.add('hold');
        placeGhost();
    }

    function clearOver() {
        document.querySelectorAll('.over').forEach((n) => n.classList.remove('over'));
    }

    function highlight() {
        clearOver();
        const el = document.elementFromPoint(mouse.x, mouse.y);
        if (!el) return;
        if (drag.kind === 'tray') {
            const slotEl = el.closest('.slot');
            const slot = slotEl && G.slots.find((s) => s.el === slotEl);
            if (slot && !slot.burger) slotEl.classList.add('over');
        } else if (el.closest('#plate')) {
            plateBox.classList.add('over');
        }
    }

    function endDrag() {
        const d = drag;
        drag = null;
        spatula.classList.remove('hold');
        clearOver();
        d.ghost.remove();
        d.srcEl.classList.remove('lifted');

        const el = document.elementFromPoint(mouse.x, mouse.y);
        if (!el) return;

        if (d.kind === 'tray') {
            const slotEl = el.closest('.slot');
            const slot = slotEl && G.slots.find((s) => s.el === slotEl);
            if (slot && !slot.burger) {
                d.srcEl.remove();
                G.trayLeft--;
                place(slot);
            }
        } else {
            const b = d.b;
            if (!b.slot || b.slot.burger !== b) return; // se quemó mientras la llevabas
            if (el.closest('#plate')) {
                if (b.side === 2 && b.p >= G.flipFrom) {
                    plate(b);
                } else {
                    popAt(b.slot.el, b.side === 1 ? 'Dale la vuelta primero' : 'Aún está cruda', '#ffd27a');
                }
            }
        }
    }

    document.addEventListener('pointerdown', (e) => {
        if (!G || G.over || e.button !== 0) return;
        mouse.x = e.clientX;
        mouse.y = e.clientY;

        const burgerEl = e.target.closest('.burger');
        if (!burgerEl) return;
        e.preventDefault();

        // Hamburguesa de la bandeja -> se arrastra a la parrilla
        if (burgerEl.classList.contains('tray-burger')) {
            startDrag('tray', burgerEl, null);
            return;
        }

        // Hamburguesa de la parrilla
        const slot = G.slots.find((s) => s.burger && s.burger.el === burgerEl);
        if (!slot) return;
        const b = slot.burger;
        if (b.flipping) return;

        const r = b.el.getBoundingClientRect();
        const dx = e.clientX - (r.left + r.width / 2);

        if (Math.abs(dx) > r.width * 0.22) {
            // Agarrada por un lado con la espátula: gesto de dar la vuelta
            gesture = { b, dir: Math.sign(dx), startX: e.clientX, w: r.width };
            spatula.classList.add('hold');
        } else {
            // Agarrada por el centro: se lleva al plato
            startDrag('grill', burgerEl, b);
        }
    });

    document.addEventListener('pointermove', (e) => {
        mouse.x = e.clientX;
        mouse.y = e.clientY;
        spatula.style.transform = `translate(${mouse.x}px, ${mouse.y}px)`;
        if (!G) return;

        if (drag) {
            placeGhost();
            highlight();
        }

        if (gesture) {
            const g = clamp(((e.clientX - gesture.startX) * -gesture.dir) / (gesture.w * 0.85), 0, 1);
            const patty = gesture.b.el.firstChild;
            patty.style.transform = `rotate(${-gesture.dir * g * 20}deg) translateY(${-g * 8}px)`;

            if (g >= 1) {
                const b = gesture.b;
                patty.style.transform = '';
                gesture = null;
                spatula.classList.remove('hold');
                attemptFlip(b);
            }
        }
    });

    document.addEventListener('pointerup', () => {
        if (!G) return;
        if (gesture) {
            gesture.b.el.firstChild.style.transform = '';
            gesture = null;
            spatula.classList.remove('hold');
        }
        if (drag) endDrag();
    });

    document.addEventListener('keydown', (e) => {
        if (!G || G.finished) return;
        if (e.key === 'Escape' || e.key === 'Backspace') {
            finish(); // cancelar: solo cuentan las hamburguesas que ya estén en el plato
        }
    });

    window.addEventListener('message', (e) => {
        const d = e.data;
        if (!d) return;
        if (d.action === 'open') {
            start(d);
        } else if (d.action === 'close') {
            cancelAnimationFrame(raf);
            cleanupFloating();
            app.classList.remove('show');
            banner.classList.remove('show');
            G = null;
        }
    });
})();