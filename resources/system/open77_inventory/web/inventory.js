(() => {
    const bridge = window.Open77;
    if (!bridge) return;
    const ui = document.querySelector("#inventory");
    const get = id => document.getElementById(id);
    const groups = [...document.querySelectorAll("[data-group]")];
    const tabs = [...document.querySelectorAll("[data-tab]")];
    const available = { weapons: "weaponsAvailable", clothing: "equipmentAvailable", gadgets: "gadgetsAvailable", backpack: "backpackAvailable" };
    const search = get("item-search");
    const equippedOnly = get("equipped-only");
    const backpackCategory = get("backpack-category");
    const slotView = get("clothing-slot-view");
    const backToSlots = get("back-to-slots");
    let tab = "inventory", selected = null, clothingSlot = null, data = {};

    function drawDetail(category, row) {
        const art = get("detail-art");
        const illustration = row?.name ? window.inventoryIllustration(category, row) : null;
        art.replaceChildren();
        if (illustration) art.append(illustration);
        art.hidden = !illustration;
        get("detail-state").textContent = row ? row.name ? (row.equipped === false ? "Carried" : "Equipped") : "Empty" : "";
        get("detail-slot").textContent = row?.slot ?? "";
        get("detail-name").textContent = row ? row.name ?? "Empty slot" : "Select a slot";
        get("detail-quantity").textContent = row?.quantity ? "Quantity: " + row.quantity : "";
        get("detail-record").textContent = row?.record ?? "";
    }

    function drawGroup(group) {
        const category = group.dataset.group;
        group.hidden = tab === "inventory" ? !["weapons", "clothing", "backpack"].includes(category) : category !== tab;
        if (group.hidden) return;

        const rows = Array.isArray(data[category]) ? data[category] : [];
        const ready = data[available[category]];
        const query = search.value.trim().toLowerCase();
        const backpack = category === "backpack";
        const visible = rows.filter(row => (!equippedOnly.checked || (row.name && row.equipped !== false))
            && (!backpack || !backpackCategory.value || row.category === backpackCategory.value)
            && [row.name, row.slot].some(value => value?.toLowerCase().includes(query)));
        if (backpack) visible.sort((a, b) => a.name.localeCompare(b.name));
        const items = group.querySelector(".items");
        const empty = group.querySelector(".empty");
        group.querySelector(".slot-count").textContent = ready
            ? (backpack ? visible.length + " items" : rows.filter(row => row.name).length + " / " + rows.length + " equipped") : "";
        empty.hidden = ready && visible.length > 0;
        empty.textContent = !ready ? "Equipment data unavailable."
            : rows.length > 0 ? "No matches." : backpack ? "Nothing available" : "No " + category + " equipped.";

        items.replaceChildren();
        for (const [index, row] of visible.entries()) {
            const itemCategory = row.category ?? category;
            const key = category + ":" + (backpack ? row.record + ":" + index : row.slot);
            const button = document.createElement("button");
            const title = document.createElement("span");
            const name = document.createElement("strong");
            button.type = "button";
            button.className = "item";
            button.dataset.empty = String(!row.name);
            button.setAttribute("aria-pressed", String(key === selected));
            title.className = "slot-label";
            title.textContent = row.slot;
            name.textContent = row.name ?? "Empty";
            button.append(title);
            const illustration = row.name ? window.inventoryIllustration(itemCategory, row) : null;
            if (illustration) button.append(illustration);
            button.append(name);
            if (category === "clothing") button.dataset.slot = row.slot;
            if (backpack) {
                button.setAttribute("aria-label", row.name);
                button.title = row.name;
            }
            button.addEventListener("click", () => {
                if (category === "clothing") {
                    clothingSlot = row.slot;
                    draw();
                    backToSlots.focus();
                    return;
                }
                selected = key;
                for (const item of ui.querySelectorAll(".item[aria-pressed=true]")) {
                    item.setAttribute("aria-pressed", "false");
                }
                button.setAttribute("aria-pressed", "true");
                drawDetail(itemCategory, row);
            });
            items.append(button);
            if (key === selected) drawDetail(itemCategory, row);
        }
        if (backpack) {
            for (let index = visible.length; index < 100; index++) {
                const cell = document.createElement("span");
                cell.className = "empty-pack-slot";
                cell.setAttribute("aria-hidden", "true");
                items.append(cell);
            }
        }
    }

    const mapStatus = get("map-status");
    get("open-map").addEventListener("click", () => {
        mapStatus.hidden = true;
        bridge.emit("inventory:openMap", {});
    });
    bridge.on("inventory:mapError", () => {
        mapStatus.textContent = "Map unavailable. Try again shortly.";
        mapStatus.hidden = false;
    });
    get("open-cyberware").addEventListener("click", () => bridge.emit("inventory:manageCyberware", {}));

    const implantSlots = {
        operating_system: "Operating system", arms: "Arms", legs: "Legs",
        self_ice: "Self-ICE", purge: "Purge"
    };
    const implantProfiles = {
        cyberdeck: "Cyberdeck", gorilla_arms: "Gorilla Arms", double_jump: "Double Jump",
        self_ice: "Self-ICE", active_purge: "Active Purge"
    };
    let installedImplants = null, selectedImplant = "operating_system";
    const readable = value => String(value ?? "").replace(/[_-]/g, " ").replace(/^./, char => char.toUpperCase());
    function showImplant(slot) {
        selectedImplant = slot;
        const implant = installedImplants?.[slot];
        get("implant-detail-slot").textContent = implantSlots[slot];
        get("implant-detail-name").textContent = implant
            ? implantProfiles[implant.profile] || readable(implant.definition)
            : installedImplants ? "Empty slot" : "Implant data unavailable";
        get("implant-detail-grade").textContent = implant
            ? [implant.grade && readable(implant.grade), implant.active ? "Active" : "Installed · inactive"].filter(Boolean).join(" · ")
            : "";
        for (const button of get("implant-slots").children) {
            button.setAttribute("aria-pressed", String(button.dataset.slot === slot));
        }
    }
    function drawImplants() {
        const list = get("implant-slots");
        list.replaceChildren();
        for (const [slot, label] of Object.entries(implantSlots)) {
            const button = document.createElement("button");
            button.type = "button";
            button.dataset.slot = slot;
            const name = document.createElement("span");
            name.textContent = label;
            const state = document.createElement("strong");
            const implant = installedImplants?.[slot];
            state.textContent = implant ? implantProfiles[implant.profile] || readable(implant.definition)
                : installedImplants ? "Empty" : "Unavailable";
            button.append(name, state);
            button.addEventListener("click", () => showImplant(slot));
            list.append(button);
        }
        showImplant(selectedImplant);
    }
    function requestImplants() {
        installedImplants = null;
        get("implant-status").textContent = "Loading implants…";
        drawImplants();
        bridge.emit("inventory:requestImplants", {});
    }
    bridge.on("inventory:implants", response => {
        installedImplants = response?.available === true ? response.slots ?? {} : null;
        const reason = response?.reason;
        get("implant-status").textContent = installedImplants ? "" : reason
            ? `Implant data unavailable (${reason}).` : "Implant data unavailable.";
        drawImplants();
    });

    function draw() {
        get("cyberware-view").hidden = tab !== "cyberware";
        ui.dataset.view = clothingSlot ? "clothing-slot" : tab;
        slotView.hidden = !clothingSlot;
        requestAnimationFrame(syncPreview);
        const loadoutEmpty = ["weapons", "clothing"].every(category =>
            data[available[category]] &&
            (!Array.isArray(data[category]) || !data[category].some(row => row.name)));
        get("inventory-empty").hidden = tab !== "inventory" || !!clothingSlot || !loadoutEmpty;
        get("open-clothing").hidden = tab === "clothing";
        get("clothing-view-title").hidden = tab !== "clothing";
        const clothing = Array.isArray(data.clothing) ? data.clothing : [];
        const worn = clothing.filter(row => row.name).length;
        get("character-clothing").textContent = data.equipmentAvailable
            ? worn + " clothing slots equipped" : "";
        if (clothingSlot) {
            get("clothing-slot-title").textContent = clothingSlot === "Feet" ? "Shoes" : clothingSlot;
            const row = clothing.find(item => item.slot === clothingSlot);
            drawDetail("clothing", row ?? {slot: clothingSlot});
            if (!data.equipmentAvailable) get("detail-name").textContent = "Equipment data unavailable.";
            return;
        }
        drawDetail();
        for (const group of groups) drawGroup(group);
    }

    function showTab(view) {
        if (tab === view && !clothingSlot) return;
        clothingSlot = null;
        tab = view;
        if (tab === "cyberware") requestImplants();
        selected = null;
        for (const button of tabs) button.setAttribute("aria-pressed", String(button.dataset.tab === view));
        draw();
    }

    for (const button of tabs) {
        button.addEventListener("click", () => showTab(button.dataset.tab));
    }
    get("open-clothing").addEventListener("click", () => {
        showTab("clothing");
        get("clothing-view-title").focus();
    });

    backToSlots.addEventListener("click", () => {
        const previous = clothingSlot;
        clothingSlot = null;
        draw();
        [...ui.querySelectorAll(".item[data-slot]")].find(button => button.dataset.slot === previous)?.focus();
    });
    search.addEventListener("input", draw);
    equippedOnly.addEventListener("change", draw);
    backpackCategory.addEventListener("change", () => { selected = null; draw(); });
    const previewStage = get("character-stage");
    const previewControls = get("preview-controls");
    const previewStatus = get("preview-status");
    let previewRequested = false;
    let previewFrame = null;
    for (const button of previewControls.querySelectorAll("[data-preview]")) {
        button.addEventListener("click", () => bridge.emit("inventory:previewControl", {action: button.dataset.preview}));
    }
    function showPreview(open, message) {
        previewControls.hidden = !open;
        ui.classList.toggle("previewing", open);
        previewStatus.textContent = message || "";
    }
    function syncPreview() {
        if (ui.hidden || ui.dataset.view !== "inventory") {
            if (previewRequested) bridge.emit("inventory:previewClose", {});
            previewRequested = false;
            previewFrame = null;
            showPreview(false);
            return;
        }
        const box = previewStage.getBoundingClientRect();
        if (box.height <= 0 || !window.innerHeight) return;
        const values = [box.left, box.top, box.width, box.height, window.innerWidth, window.innerHeight];
        const key = values.map(value => Math.round(value)).join(":");
        if (key === previewFrame) return;
        previewFrame = key;
        for (const [name, value] of [["left", box.left], ["top", box.top], ["width", box.width], ["height", box.height]]) {
            ui.style.setProperty("--preview-" + name, value + "px");
        }
        const frame = {
            x: (box.left + box.width / 2 - window.innerWidth / 2) / window.innerHeight,
            y: (box.top + box.height / 2 - window.innerHeight / 2) / window.innerHeight,
            height: box.height / window.innerHeight,
        };
        bridge.emit(previewRequested ? "inventory:previewFrame" : "inventory:previewOpen", frame);
        previewRequested = true;
    }
    const queuePreviewFrame = () => requestAnimationFrame(syncPreview);
    window.addEventListener("resize", queuePreviewFrame);
    ui.addEventListener("scroll", queuePreviewFrame, {passive: true});
    bridge.on("inventory:previewState", state => {
        if (!ui.hidden && previewRequested && ui.dataset.view === "inventory") {
            showPreview(state.open === true, state.message);
        }
    });
    const close = () => bridge.emit("inventory:close", {});
    get("close").addEventListener("click", close);
    document.addEventListener("keydown", event => {
        if (!ui.hidden && !event.repeat && (event.key === "Escape" || (event.target !== search && event.key.toLowerCase() === "i"))) {
            event.preventDefault();
            close();
        }
    });
    bridge.on("inventory:balance", balance => {
        const amount = balance?.amount;
        get("eddies").textContent = "€$ " + (typeof amount === "string" && /^\d+$/.test(amount)
            ? amount.replace(/\B(?=(\d{3})+(?!\d))/g, ",") : "—");
    });
    bridge.on("inventory:open", () => { get("eddies").textContent = "€$ —"; ui.hidden = false; mapStatus.hidden = true; if (tab === "cyberware") requestImplants(); draw(); get("close").focus(); });
    bridge.on("inventory:close", () => {
        ui.hidden = true;
        previewRequested = false;
        previewFrame = null;
        showPreview(false);
        if (clothingSlot) {
            clothingSlot = null;
            draw();
        }
    });
    bridge.on("inventory:cyberdeck", deck => {
        if (!deck || !Number.isFinite(deck.ram) || !(deck.maxRam > 0)) {
            get("deck-ram").textContent = "Cyberdeck data unavailable";
            get("deck-meter").value = 0;
            get("deck-regen").textContent = "";
            return;
        }
        const ram = Math.floor(Math.min(deck.ram, deck.maxRam) * 10) / 10;
        get("deck-ram").textContent = ram + " / " + deck.maxRam + " RAM";
        const meter = get("deck-meter");
        meter.max = deck.maxRam;
        meter.value = ram;
        get("deck-regen").textContent = deck.regen + " RAM per second";
    });
    bridge.on("inventory:data", incoming => { data = incoming ?? {}; draw(); });
    bridge.on("inventory:probe", () => bridge.emit("inventory:ready", {}));
    bridge.emit("inventory:ready", {});
})();
