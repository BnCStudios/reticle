// Served as /resources/testharnessreport.js, the file that upstream leaves to
// whoever runs the tests. Both browsers get this one.
(function () {
  // A page in a frame or a second window is not the test.
  if (window.parent !== window || window.opener) return;
  var log = console.log, out = console, stringify = JSON.stringify;
  setup({ output: false });
  add_completion_callback(function (tests, status) {
    var rows = [];
    for (var i = 0; i < tests.length; i++) {
      var t = tests[i];
      rows[i] = [String(t.name), t.status, t.message === null || t.message === undefined ? "" : String(t.message)];
    }
    log.call(out, "web-tests:" + stringify({
      status: status.status,
      message: status.message === null || status.message === undefined ? "" : String(status.message),
      tests: rows
    }));
  });
})();
