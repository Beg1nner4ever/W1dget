const updated = document.querySelector("#updated");
const headline = document.querySelector("#headline");
let count = 7;

setInterval(() => {
  count = count === 7 ? 3 : 7;
  headline.textContent = `${count} lights on`;
  updated.textContent = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
}, 8000);
