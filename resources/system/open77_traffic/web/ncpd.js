(() => {
    const bridge = window.Open77;
    if (!bridge) return;
    const menu = document.querySelector("#menu");
    const vehicle = document.querySelector("#vehicle");
    const subject = document.querySelector("#subject");
    const activity = document.querySelector("#activity");
    const close = document.querySelector("#close");
    const dossier = document.querySelector("#dossier");
    const warrantList = document.querySelector("#warrants-list");
    const warrantStatus = document.querySelector("#warrants-status");
    const warrantNext = document.querySelector("#warrants-next");
    const portrait = document.querySelector("#portrait");
    const photoState = document.querySelector("#photo-state");
    const wanted = document.querySelector("#wanted-status");
    const fines = document.querySelector("#fines");
    const dialogue = document.querySelector("#street-dialogue");
    const dialogueLog = document.querySelector("#dialogue-log");
    const choices = document.querySelector("#dialogue-choices");
    const dialogueLabels = {
        identify: "May I see your ID?",
        question: "What happened?",
        destination: "Where are you going?",
        reason: "Why are you here?",
        reassure: "Take it easy. I just need to ask a question.",
        press: "Tell me why you're here.",
        confront: "I don’t believe you. Tell me the truth.",
        warrant: "Check for a warrant",
        arrest: "Place under arrest",
    };

    function setChoices(actions) {
        choices.replaceChildren();
        for (const action of actions) {
            if (!Object.hasOwn(dialogueLabels, action)) continue;
            const button = document.createElement("button");
            button.type = "button";
            button.dataset.action = action;
            button.textContent = dialogueLabels[action];
            choices.append(button);
        }
        (choices.firstElementChild ?? close).focus();
    }
    const title = document.querySelector("#title");
    const workspace = document.querySelector(".workspace");
    const duty = document.querySelector(".duty-controls");

    function setDialogue(active) {
        dialogue.hidden = !active;
        workspace.hidden = active;
        duty.hidden = active;
        title.textContent = active ? "Street questioning" : "Mobile Data Terminal";
    }

    function addLine(speaker, message) {
        const row = document.createElement("li");
        const name = document.createElement("strong");
        name.textContent = speaker;
        row.append(name, document.createTextNode(message));
        dialogueLog.append(row);
        while (dialogueLog.children.length > 20) dialogueLog.firstElementChild.remove();
        dialogueLog.scrollTop = dialogueLog.scrollHeight;
    }

    close.addEventListener("click", () => bridge.emit("ncpd:close", {}));
    document.addEventListener("keydown", event => {
        if (menu.hidden || (event.key !== "Escape" && event.key !== "F5")) return;
        event.preventDefault();
        if (!event.repeat) bridge.emit("ncpd:close", {});
    });
    menu.addEventListener("submit", event => event.preventDefault());
    menu.addEventListener("click", event => {
        const button = event.target.closest("button[data-action]");
        if (!button || menu.hidden) return;
        const { action, value } = button.dataset;
        if (!dialogue.hidden) {
            addLine("You", button.textContent);
            bridge.emit("ncpd:action", { action });
            return;
        }
        if (action === "warrants") {
            warrantStatus.textContent = "Loading active warrants…";
            warrantNext.hidden = true;
            warrantList.replaceChildren();
        }
        activity.replaceChildren();
        if (action === "plate" || action === "records") dossier.hidden = true;
        bridge.emit("ncpd:action", {
            action,
            value: value ?? (action === "records" ? subject.value.trim() : vehicle.value.trim()),
        });
    });

    bridge.on("ncpd:dialogueOpen", () => {
        setDialogue(true);
        dialogueLog.replaceChildren();
        menu.hidden = false;
        setChoices([]);
    });
    bridge.on("ncpd:dialogueReply", ({ speaker, message, choices: actions, ended }) => {
        if (dialogue.hidden || menu.hidden) return;
        addLine(speaker ?? "NCPD", message);
        setChoices(!ended && Array.isArray(actions) ? actions : []);
    });

    bridge.on("ncpd:open", ({ plate, message } = {}) => {
        setDialogue(false);
        menu.hidden = false;
        close.focus();
        if (message) {
            dossier.hidden = true;
            vehicle.value = plate ?? "";
            activity.replaceChildren();
            showReply(message);
        }
    });
    bridge.on("ncpd:close", () => {
        menu.hidden = true;
        dossier.hidden = true;
        warrantList.replaceChildren();
        warrantStatus.textContent = "";
        warrantNext.hidden = true;
    });
    bridge.on("ncpd:warrantList", ({ items, cursor, error } = {}) => {
        if (menu.hidden || !dialogue.hidden) return;
        warrantList.replaceChildren();
        const rows = Array.isArray(items) ? items : [];
        warrantStatus.textContent = error || (rows.length ? "" : "No active warrants found.");
        for (const row of rows) {
            const item = document.createElement("li");
            const button = document.createElement("button");
            button.type = "button";
            button.dataset.action = "records";
            button.dataset.value = row.subject;
            button.textContent = row.kind + " · " + (row.name || row.subject);
            item.append(button);
            warrantList.append(item);
        }
        warrantNext.dataset.value = cursor || "";
        warrantNext.hidden = !cursor;
    });
    bridge.on("ncpd:record", ({ dossier: record, photoPending }) => {
        document.querySelector("#driver-name").textContent = record.name ?? "Subject record";
        document.querySelector("#driver-id").textContent = record.subject;
        document.querySelector("#driver-registration").textContent =
            record.registration ? "Registration " + record.registration : "";
        wanted.textContent = record.wanted === true ? "WANTED BY NCPD"
            : record.wanted === false ? "No active warrant" : "Wanted status unavailable";
        wanted.classList.toggle("is-wanted", record.wanted === true);
        const rows = Array.isArray(record.fines) ? record.fines : record.finesAvailable ? [] : null;
        fines.replaceChildren();
        const entries = rows?.length
            ? rows.map(row => {
                const labels = { paid: "Paid", refused: "Refused", arrested: "Refused · Driver arrested", issued: "Issued" };
                return row.offence + " · " + row.fine + " eddies · " + (labels[row.disposition] ?? "Issued");
            })
            : [rows ? "No fines on record" : "Fine records unavailable"];
        for (const entry of entries) {
            const li = document.createElement("li");
            li.textContent = entry;
            fines.append(li);
        }
        portrait.hidden = true;
        portrait.removeAttribute("src");
        photoState.hidden = false;
        photoState.textContent = photoPending ? "Capturing photo…" : "Photo unavailable";
        dossier.hidden = false;
    });
    bridge.on("ncpd:portrait", ({ jpeg, status }) => {
        if (dossier.hidden) return;
        if (typeof jpeg === "string" && jpeg.startsWith("/9j/")) {
            portrait.src = "data:image/jpeg;base64," + jpeg;
            portrait.hidden = false;
            photoState.hidden = true;
        } else {
            photoState.textContent = status || "Photo unavailable";
        }
    });
    bridge.on("ncpd:reply", ({ message }) => {
        if (dialogue.hidden) showReply(message);
        else addLine("NCPD", message);
    });

    function showReply(message) {
        const row = document.createElement("li");
        row.textContent = message;
        activity.append(row);
        while (activity.children.length > 12) activity.firstElementChild.remove();
    }
    bridge.emit("ncpd:ready", {});
})();
