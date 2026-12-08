const CACHE_NAME="seba-webapp-v2";
const APP_FILES=["./","./customer-premium.html","./seba-driver-updated.html","./seba-admin-live-location.html","./manifest.webmanifest","./customer.webmanifest","./driver.webmanifest","./seba-icon.svg"];
self.addEventListener("install",event=>{
  event.waitUntil(caches.open(CACHE_NAME).then(cache=>cache.addAll(APP_FILES)).then(()=>self.skipWaiting()));
});
self.addEventListener("activate",event=>{
  event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k!==CACHE_NAME).map(k=>caches.delete(k)))).then(()=>self.clients.claim()));
});
self.addEventListener("fetch",event=>{
  const req=event.request;
  if(req.method!=="GET")return;
  const url=new URL(req.url);
  if(url.origin!==self.location.origin)return;
  if(req.mode==="navigate"){
    event.respondWith(fetch(req).then(res=>{
      const copy=res.clone();caches.open(CACHE_NAME).then(cache=>cache.put(req,copy));return res;
    }).catch(async()=>{
      return (await caches.match(req))||(await caches.match("./"))||Response.error();
    }));
    return;
  }
  event.respondWith(caches.match(req).then(hit=>hit||fetch(req).then(res=>{
    if(res.ok){const copy=res.clone();caches.open(CACHE_NAME).then(cache=>cache.put(req,copy));}
    return res;
  })));
});