import {defineConfig,devices} from '@playwright/test';

// The owner-location-closed checks run against the normal PWA. The same suite
// also needs a local, explicitly enabled GPS build; never set release flags.
const gated = /(?:^|[\\/])(?:assigned-driver-vehicles|b01-pairing|owner-route-(?:draft|push|watch))\.spec\.ts$/;
const enabled = 'http://127.0.0.1:4174';
const targets = [
 {name:'desktop', use:{...devices['Desktop Chrome']}},
 {name:'mobile', use:{...devices['Pixel 7']}},
];

export default defineConfig({
 testDir:'./tests',
 workers:1, // update tests deliberately replace dist/sw.js and restore it
 timeout:45000,
 use:{baseURL:'http://127.0.0.1:4173'},
 projects:[
  ...targets.map(target=>({...target,testIgnore:gated})),
  ...targets.map(target=>({name:target.name+'-features',testMatch:gated,use:{...target.use,baseURL:enabled}})),
 ],
 webServer:[
  {command:'npm run preview -- --host 127.0.0.1 --port 4173 --strictPort',url:'http://127.0.0.1:4173',reuseExistingServer:false},
  {command:'npm --prefix ../api start',url:'http://127.0.0.1:3001/api/health/live',reuseExistingServer:false},
  {
   command:'node node_modules/vite/bin/vite.js build --outDir dist-feature-test --logLevel error && node node_modules/vite/bin/vite.js preview --host 127.0.0.1 --port 4174 --strictPort --outDir dist-feature-test',
   url:enabled,reuseExistingServer:false,timeout:120000,
   env:{
    VITE_SCC_B01_ANDROID_ENABLED:'true',
    VITE_SCC_DRIVER_INVITATION_LINKS_ENABLED:'true',
    VITE_SCC_COMPANY_DRIVER_LINKS_ENABLED:'true',
    VITE_SCC_OWNER_ROUTE_WATCH_ENABLED:'true',
    VITE_SCC_OWNER_ROUTE_PUSH_ENABLED:'true',
    VITE_SCC_OWNER_ROUTE_SUGGEST_ENABLED:'true',
    VITE_SCC_PERSONAL_GPS_PILOT_ENABLED:'true',
    VITE_SCC_ROUTE_WATCH_NATIVE_CONSENT:'true',
    VITE_SCC_MAP_TILE_PROVIDER:'osm-standard',
   }
  },
 ],
});
