import hashlib
sha=lambda x:hashlib.sha256(x).hexdigest()
DOC='/docs/5.3/examples/dashboard/'
ROUTES={
DOC:('new-dashboard.html','text/html','d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c'),
'/docs/5.3/dist/css/bootstrap.min.css':('bootstrap.min.css','text/css','9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d'),
DOC+'dashboard.css':('dashboard.css','text/css','36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d')}
