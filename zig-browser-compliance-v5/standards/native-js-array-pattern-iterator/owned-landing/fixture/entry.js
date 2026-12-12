const anchor = document.getElementById("target");
let trace = "";
const marker = {};
function makeInput(name, item) {
    return {
        [Symbol.iterator]() {
            trace += name + "i";
            return {
                next() {
                    trace += name + "n";
                    return { done: false, value: item };
                },
                return() {
                    trace += name + "r";
                    if (name === "i") throw 23;
                    return {};
                }
            };
        }
    };
}
function init() {
    trace += "x";
    throw marker;
}
try {
    let [[x = init()]] = makeInput("o", makeInput("i", undefined));
} catch (err) {
    trace += err === marker ? "t" : "X";
}
anchor.textContent = trace;
if (trace === "oioniiinxirort") anchor.href = "done.html";
