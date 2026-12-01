const bridge = window.Open77;
const form = document.querySelector("form");
const digits = form.elements.digits;
const statusMessage = document.querySelector("#status");
const submit = form.querySelector('[type="submit"]');
const close = () => bridge.emit("plate:close", {});

bridge.on("plate:open", ({plate}) => {
    digits.value = plate.slice(2);
    statusMessage.textContent = "";
    submit.disabled = false;
    form.hidden = false;
    digits.focus();
    digits.select();
});
bridge.on("plate:close", () => { form.hidden = true; });
bridge.on("plate:error", ({message}) => {
    statusMessage.textContent = message || "Could not register the plate.";
    submit.disabled = false;
    digits.focus();
});
form.addEventListener("submit", event => {
    event.preventDefault();
    submit.disabled = true;
    statusMessage.textContent = "";
    bridge.emit("plate:select", {digits: digits.value});
});
document.querySelector("#later").addEventListener("click", close);
document.addEventListener("keydown", event => {
    if (event.key === "Escape" && !form.hidden) close();
});
bridge.emit("plate:ready", {});
