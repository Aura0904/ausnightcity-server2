const bridge = window.Open77;
const menu = document.querySelector("main");
const previewStatus = document.querySelector("#preview-status");
const slotList = document.querySelector("#clothing-slots");
const equipButton = document.querySelector("#equip-look");
const presetPicker = document.querySelector("#saved-presets");
const presetName = document.querySelector("#preset-name");
const savePreset = document.querySelector("#save-preset");
const presetStatus = document.querySelector("#preset-status");
let savedPresets = [];
let presetsAvailable = false;
let savingPreset = false;
const garageOptions = document.querySelector("#garage-options");
const close = () => bridge.emit("uniform:close", {});

document.querySelector("#close").addEventListener("click", close);

const choices = () => Object.fromEntries(
    [...slotList.querySelectorAll("select")].filter(select => select.value)
        .map(select => [select.name, select.value])
);
const presetChoices = () => Object.fromEntries(
    [...slotList.querySelectorAll("select")]
        .map(select => [select.name, select.value || select.dataset.currentChoice])
        .filter(([, choice]) => choice)
);
function updateButtons() {
    savePreset.disabled = !presetsAvailable || savingPreset || !presetName.value.trim()
        || !Object.values(presetChoices()).some(choice => choice !== "empty");
    const empty = Object.keys(choices()).length === 0;
    equipButton.disabled = empty;
}
function drawSlots(rows) {
    slotList.replaceChildren();
    for (const row of rows) {
        if (row.slot === "Outfit") continue;
        const label = document.createElement("label");
        label.className = "clothing-slot";
        const name = document.createElement("span");
        name.textContent = row.label;
        const current = document.createElement("small");
        current.textContent = "Equipped: " + row.current;
        name.append(current);
        const select = document.createElement("select");
        select.name = row.slot;
        select.dataset.currentChoice = row.currentChoice || "";
        select.setAttribute("aria-label", row.label);
        select.append(new Option("Keep equipped", ""), new Option("Clear slot", "empty"));
        const options = Array.isArray(row.options) ? row.options : Object.values(row.options || {});
        for (const item of options) select.append(new Option(item.label, item.id));
        select.addEventListener("change", previewSelection);
        label.append(name, select);
        slotList.append(label);
    }
    updateButtons();
}
function setPreset(preset) {
    for (const select of slotList.querySelectorAll("select")) {
        const choice = preset[select.name];
        select.value = [...select.options].some(option => option.value === choice) ? choice : "";
    }
    previewSelection();
}
function previewSelection() {
    updateButtons();
    previewStatus.textContent = "Loading preview…";
    bridge.emit("uniform:preview", {choices: choices()});
}
function drawPresets(prompt) {
    presetPicker.replaceChildren(new Option(prompt, ""));
    savedPresets.forEach((preset, index) => presetPicker.append(new Option(preset.name, String(index))));
    presetPicker.disabled = savedPresets.length === 0;
}
presetName.addEventListener("input", updateButtons);
presetPicker.addEventListener("change", () => {
    if (presetPicker.value === "") return;
    const preset = savedPresets[Number(presetPicker.value)];
    presetName.value = preset.name;
    setPreset(preset.choices);
});
savePreset.addEventListener("click", () => {
    savingPreset = true;
    updateButtons();
    presetStatus.hidden = false;
    presetStatus.textContent = "Saving preset…";
    bridge.emit("uniform:savePreset", {name: presetName.value.trim(), choices: presetChoices()});
});
bridge.on("uniform:presets", result => {
    savingPreset = false;
    if (result?.presets) {
        presetsAvailable = true;
        savedPresets = Array.isArray(result.presets) ? result.presets : Object.values(result.presets);
        drawPresets(savedPresets.length ? "Choose a saved preset" : "No saved presets");
    } else if (!presetsAvailable) {
        drawPresets("Presets unavailable");
    }
    presetStatus.textContent = result?.message || "";
    presetStatus.hidden = !presetStatus.textContent;
    updateButtons();
});
document.querySelector("#patrol-preset").addEventListener("click", () => {
    setPreset({Head: "empty", Face: "empty", OuterChest: "ashfold_jacket",
        InnerChest: "ashfold_shirt", Legs: "ashfold_pants", Feet: "ashfold_boots_1"});
});
document.querySelector("#maxtac-preset").addEventListener("click", () => {
    setPreset({Head: "helmet", Face: "empty", OuterChest: "armor",
        InnerChest: "empty", Legs: "trousers"});
});
equipButton.addEventListener("click", () => {
    previewStatus.textContent = "Applying clothing…";
    equipButton.disabled = true;
    bridge.emit("uniform:select", {choices: choices()});
});
bridge.on("uniform:previewResult", result => {
    previewStatus.textContent = result?.ok ? "" : (result?.reason || "Stand on foot with your character fully loaded.");
    updateButtons();
});
document.addEventListener("keydown", event => {
    if (event.key === "Escape" && !menu.hidden) close();
});
bridge.on("uniform:visibility", state => {
    menu.hidden = state?.visible !== true;
    previewStatus.textContent = "";
    const previousBay = garageOptions.querySelector("select")?.value;
    garageOptions.replaceChildren();
    if (menu.hidden) return;
    const garage = state.garage;
    const vehicles = Array.isArray(garage?.vehicles) ? garage.vehicles : null;
    document.querySelector("#title").textContent = vehicles ? "NCPD Vehicle Garage" : "NCPD Wardrobe";
    document.querySelectorAll(".wardrobe-option").forEach(row => { row.hidden = !!vehicles; });
    garageOptions.hidden = !vehicles;
    if (vehicles) {
        const bayLabel = document.createElement("label");
        bayLabel.textContent = "Spawn bay ";
        const bays = document.createElement("select");
        bayLabel.append(bays);
        for (const bay of garage.bays || []) {
            const option = new Option("Bay " + bay.number + (bay.blocked ? " · Occupied" : " · Available"), bay.number);
            option.dataset.blocked = String(bay.blocked);
            bays.append(option);
        }
        const available = [...bays.options].filter(option => option.dataset.blocked !== "true");
        bays.value = available.some(option => option.value === previousBay)
            ? previousBay : (available[0]?.value || bays.options[0]?.value || "");
        bays.disabled = bays.options.length === 0;
        garageOptions.append(bayLabel);
        const addOption = (parent, label, action, model) => {
            const button = document.createElement("button");
            button.type = "button";
            button.textContent = label;
            if (action === "spawn" || action === "preview") {
                const update = () => { button.disabled = !bays.selectedOptions[0] || bays.selectedOptions[0].dataset.blocked === "true"; };
                bays.addEventListener("change", update);
                update();
            }
            button.addEventListener("click", () => bridge.emit("garage:select", { action, model, bay: Number(bays.value) }));
            parent.append(button);
        };
        vehicles.forEach(vehicle => {
            const row = document.createElement("div");
            row.className = "uniform";
            const label = document.createElement("span");
            label.textContent = vehicle.label;
            row.append(label);
            addOption(row, "Preview", "preview", vehicle.id);
            addOption(row, "Spawn", "spawn", vehicle.id);
            garageOptions.append(row);
        });
        addOption(garageOptions, "Return issued vehicle", "return", "");
        addOption(garageOptions, "Refresh bay availability", "open", "");
        garageOptions.querySelector("button")?.focus();
    } else {
        savedPresets = [];
        presetsAvailable = false;
        savingPreset = false;
        presetName.value = "";
        presetStatus.hidden = true;
        drawPresets("Loading presets");
        drawSlots(state.wardrobe || []);
        slotList.querySelector("select")?.focus();
    }
});
bridge.emit("uniform:ready", {});
