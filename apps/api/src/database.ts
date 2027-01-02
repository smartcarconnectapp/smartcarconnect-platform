import {createContact33} from './contact33.js';
import {createMaintenanceMileagePush} from './maintenance-mileage-push.js';
import {GpsLiveDemand} from './gps-live-demand.js';
import {createEdgeDiagnostics} from './gps-edge-diagnostics.js';
import {createSpeedPushService} from './owner-speed-push.js';
import {createStopPushService} from './owner-stop-push.js';
import {createRoutinePushService} from './owner-routine-push.js';
import {createEdgeArchiveStore} from './edge-archive-history.js';
import {createRenewalNoticeService} from './renewal-notice.js';
import {createHandoffOwnerStore,parseHandoffPilot} from './vehicle-handoff-owner.js';
import {createB09PersonalDrive,createEmployeeInvitationTrial,createDriverInvitationLinks} from './b09-personal-drive.js';
import {createB07FleetStore} from './b07-fleet-route.js';
import {createB07Store} from './b07-answer-route.js';
import {createB06Store} from './b06-review-route.js';
import {createB05Store} from './b05-cost-route.js';
import {createB04Store} from './b04-operations-route.js';
import {createB03Store} from './b03-history-route.js';
import {createB02Store} from './b02-visibility.js';
import {createB01Store} from './b01-android.js';
import {createOwnerStationaryAlerts} from './owner-stationary-alerts.js';
import {createOwnerPositionHistory} from './owner-position-history.js';
import {companyGrantGpsQuery} from './company-grant-gps-query.js';
import {createOwnerVehicleLocationStore} from './owner-vehicle-location.js';
import {createOwnerRoutePush,createRoutePushTransport} from './owner-route-push.js';
import {createRouteSuggester} from './route-suggestion.js';
import {roadGapReview} from './road-gap.js';
import {createOwnerRouteWatch} from './owner-route-watch.js';
import {createPersonalPhoneLocationStore} from './personal-phone-location.js';
import type {PersonalNotifications} from './personal-notifications.js';
import {createCompanyDriverLocation} from './company-driver-location.js';
import {createClosedGpsDurableDeviceStore} from './b09-durable-device.js';
import {parsePersonalGpsPilot,personalGpsPilotRequested,personalGpsPilotStores,personalGpsPilotCredentialStore} from './personal-gps-pilot.js';
import {createPa03Service} from './platform-support.js';
import {createAccountRightsService} from './account-rights-route.js';
import type {CaptureResult} from './pending-capture.js';
import pg from 'pg';
import type {EvidenceResult,EvidenceRow} from './temporary-evidence.js';
import {createVehicleIdentifierCodec,parseIdentifierPayload} from './vehicle-identifiers.js';
const { Pool } = pg;
export type DatabaseHealth = {status:'ready'|'unavailable'|'unconfigured'};
export type AccountIdentity={status:'active';accountId:string;locale:string;timezone:string}|{status:'denied'|'unavailable'};
export type AccountRequest={status:'queued';requestId:string}|{status:'denied'|'unavailable'};
export type TransferResult={status:'ready';[key:string]:unknown}|{status:'invalid'|'denied'|'conflict'|'blocked'|'limit'|'unavailable';reason?:string};
export type LifecycleResult={status:'ready';periods:unknown[]}|{status:'ready';periodId:string;rows:unknown[]}|{status:'invalid'|'denied'|'limit'|'unavailable'};
export type FamilyResult={status:'ready';incoming:unknown[];shared:unknown[];outgoing:unknown[]}|{status:'invalid'|'denied'|'conflict'|'unavailable'};
export type GarageAction='list'|'create'|'edit'|'select'|'archive'|'restore';
export type GarageResult={status:'ready';garageId:string|null;selectedVehicleId:string|null;vehicles:unknown[];catalog?:unknown;privateAvailable?:boolean}|{status:'invalid'|'denied'|'unavailable'};
export type UsageResult={status:'ready';vehicleId:string;periodId:string;odometer:unknown[];estimates:unknown[];energy:unknown[];latestActual:unknown;latestEstimate:unknown;gpsEstimate?:unknown;metrics:unknown;replayed:boolean;historyLimit:number}|{status:'invalid'|'denied'|'unavailable'};
export type AnalyticsResult={status:'ready';vehicleId:string;period:string;scope:string;[key:string]:unknown}|{status:'invalid'|'denied'|'unavailable'};
export type ExpenseResult={status:'ready';vehicleId:string;periodId:string;period:string;scope:string;entries:unknown[];totals:unknown[];byCategory:unknown[];byVehicle:unknown[];categories:unknown[];count:number;truncated:boolean;replayed:boolean;cashPerKm:unknown;economicTco:null}|{status:'invalid'|'denied'|'unavailable'};
export type MemberOverviewResult={status:'ready';counts:Record<string,number|null>;asOf:string;minimumCohort:5}|{status:'denied'|'unavailable'};
const overviewKeys=['registered','enabled','newToday','new7d','new30d','activeVehicles','withPersonalVehicle','withCareRecord','withSavedProduct'] as const;
function memberOverview(r:unknown):MemberOverviewResult{
 if(!r||typeof r!=='object')return {status:'unavailable'};
 const v=r as Record<string,unknown>;
 if(v.status==='denied')return {status:'denied'};
 if(v.status!=='ready'||typeof v.asOf!=='string'||!Number.isFinite(Date.parse(v.asOf))||v.minimumCohort!==5||!v.counts||typeof v.counts!=='object')return {status:'unavailable'};
 const raw=v.counts as Record<string,unknown>,counts:Record<string,number|null>={};
 for(const k of overviewKeys){const n=raw[k];if(n===null&&k.startsWith('with'))counts[k]=null;else if(typeof n==='number'&&Number.isSafeInteger(n)&&n>=0)counts[k]=n;else return {status:'unavailable'};}
 return {status:'ready',counts,asOf:v.asOf,minimumCohort:5};
}
export type BackofficeResult={status:'ready';role:'OWNER'|'ADMIN'|'STAFF';members:unknown[]}|{status:'invalid'|'denied'|'conflict'|'unavailable'};
export type AffiliateResult={status:'ready';accounts:unknown[];offers:unknown[];links:unknown[];observations:unknown[];activationEnabled:false;payoutEnabled:false;queueEnabled?:boolean;missingCount?:number;tasks?:unknown[];c01UnlinkedRows?:unknown[]}|{status:'invalid'|'denied'|'conflict'|'unavailable'};
export type SavedResult={status:'ready';items:unknown[];autoListingNoticeIds?:string[];autoIntakeDeferred?:boolean;reorder?:{originalUrl:string;effectiveUrl:string;source:'ORIGINAL'|'AFFILIATE';disclosure:string|null}}|{status:'invalid'|'denied'|'conflict'|'limit'|'unavailable'};
export type CuratedResult={status:'ready';items:unknown[];categories:unknown[];truncated:boolean}|{status:'invalid'|'denied'|'conflict'|'unavailable'};
export type ProductMatchResult={status:'ready';vehicleId:string;periodId:string;category:string;variantKnown:boolean;matches:unknown[];requirements:unknown[];truncated:boolean}|{status:'invalid'|'denied'|'unavailable'};
export type MaintenanceResult={status:'ready';vehicleId:string;periodId:string;items:unknown[];documents:unknown[];warranties:unknown[];eligible:unknown[];asOf:string;variantKnown:boolean}|{status:'invalid'|'denied'|'unavailable'};
export type ServiceResult={status:'ready';vehicleId:string;periodId:string;entries:unknown[];eligible:unknown[];tasks:unknown[];replayed:boolean;historyLimit:number}|{status:'invalid'|'denied'|'unavailable'};
export type IdentifierResult={status:'ready';registration:string|null;vin:string|null}|{status:'invalid'|'denied'|'unavailable'};
export function createDatabase(env: NodeJS.ProcessEnv) {
  const codec=createVehicleIdentifierCodec(env.SCC_VEHICLE_IDENTIFIER_KEY_V1);
  const url=env.DATABASE_URL;
  if (!url) return {memberOverview:async():Promise<MemberOverviewResult>=>({status:'unavailable'}),fleet:async():Promise<TransferResult>=>({status:'unavailable'}),partnerIntake:async():Promise<TransferResult>=>({status:'unavailable'}),partnerWrite:async():Promise<TransferResult>=>({status:'unavailable'}),partnerWorkspace:async():Promise<TransferResult>=>({status:'unavailable'}),providerLink:async():Promise<TransferResult>=>({status:'unavailable'}),vehicleTransfer:async():Promise<TransferResult>=>({status:'unavailable'}),personalHistory:async():Promise<LifecycleResult>=>({status:'unavailable'}),pendingCapture:async():Promise<CaptureResult>=>({status:'unavailable'}),temporaryEvidence:async():Promise<EvidenceResult>=>({status:'unavailable'}),health:async():Promise<DatabaseHealth>=>({status:'unconfigured'}),establishIdentity:async():Promise<AccountIdentity>=>({status:'unavailable'}),requestAccountControl:async():Promise<AccountRequest>=>({status:'unavailable'}),familyGarage:async():Promise<FamilyResult>=>({status:'unavailable'}),personalGarage:async():Promise<GarageResult>=>({status:'unavailable'}),vehicleIdentifiers:async():Promise<IdentifierResult>=>({status:'unavailable'}),personalUsage:async():Promise<UsageResult>=>({status:'unavailable'}),personalAnalytics:async():Promise<AnalyticsResult>=>({status:'unavailable'}),personalExpenses:async():Promise<ExpenseResult>=>({status:'unavailable'}),personalServices:async():Promise<ServiceResult>=>({status:'unavailable'}),personalMaintenance:async():Promise<MaintenanceResult>=>({status:'unavailable'}),productMatches:async():Promise<ProductMatchResult>=>({status:'unavailable'}),backoffice:async():Promise<BackofficeResult>=>({status:'unavailable'}),affiliateAdmin:async():Promise<AffiliateResult>=>({status:'unavailable'}),catalogOffers:async():Promise<SavedResult>=>({status:'unavailable'}),savedProducts:async():Promise<SavedResult>=>({status:'unavailable'}),curatedProducts:async():Promise<CuratedResult>=>({status:'unavailable'}),close:async()=>{}};
  const parsed=new URL(url);
  if (!['postgres:','postgresql:'].includes(parsed.protocol)) throw new Error('Invalid database protocol');
  const trustedHost=env.SCC_ENV==='dev'||env.SCC_ENV==='production';
  if (trustedHost) {
    if (!/^aws-\d+-ap-southeast-2\.pooler\.supabase\.com$/.test(parsed.hostname)||parsed.port!=='5432'||parsed.pathname!=='/postgres'||decodeURIComponent(parsed.username)!=='scc_app_login.dlgqnjsyseshrsetdvte'||!env.DATABASE_CA_PEM) throw new Error('Invalid DEV database boundary');
    if (parsed.search||parsed.hash) throw new Error('Database URL must not override TLS settings');
  }
  const pool=new Pool({connectionString:url,max:2,connectionTimeoutMillis:5000,idleTimeoutMillis:10000,query_timeout:5000,statement_timeout:5000,ssl:trustedHost?{ca:env.DATABASE_CA_PEM,rejectUnauthorized:true}:undefined});
  pool.on('error',()=>console.error('Idle database connection failed'));
  const pilotIntent=personalGpsPilotRequested(env);
  const historyRoadSuggester=!pilotIntent&&trustedHost?createRouteSuggester(env,fetch,'history'):undefined;
  const reviewGap=env.SCC_INTERSHARE_ROAD_ENABLED==='true'&&historyRoadSuggester
   ?roadGapReview((s,values)=>pool.query(s,values),historyRoadSuggester):undefined;
  const personalGps=!pilotIntent&&trustedHost&&env.SCC_PERSONAL_PHONE_LOCATION_ENABLED==='true'&&env.SCC_OWNER_VEHICLE_LOCATION_ENABLED==='true';
  const guestEnabled=!pilotIntent&&trustedHost&&env.SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED==='true'&&env.SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED==='true'&&env.SCC_B01_ANDROID_ENABLED!=='true'&&env.SCC_B09_OWNER_TRIAL_ENABLED!=='true'&&env.SCC_B09_ACCOUNT_ENROLL_ENABLED!=='true';
  const guestQuery=(text:string,values:unknown[])=>pool.query(text,values);
  const companyGrantEnabled=trustedHost&&!pilotIntent&&env.SCC_COMPANY_GRANT_GPS_ENABLED==='true';
  const companyGrantQuery=companyGrantGpsQuery(guestQuery,companyGrantEnabled);
  const edgeId=(v:string|undefined):v is string=>typeof v==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
  const edgeAll=env.SCC_GPS_EDGE_ALL_AUTHORIZED==='true';
  const edgePilotDevice=edgeId(env.SCC_GPS_EDGE_PILOT_DEVICE_ID)?env.SCC_GPS_EDGE_PILOT_DEVICE_ID:null;
  const edgePilotVehicle=edgeId(env.SCC_GPS_EDGE_PILOT_VEHICLE_ID)?env.SCC_GPS_EDGE_PILOT_VEHICLE_ID:null;
  const edgeBatchEnabled=trustedHost&&!pilotIntent&&env.SCC_GPS_EDGE_BATCH_ENABLED==='true'&&(edgeAll||!!edgePilotDevice&&!!edgePilotVehicle);
  const speedEnabled=edgeBatchEnabled&&env.SCC_OWNER_SPEED_ALERTS_ENABLED==='true';
  const edgeDeviceAllowed=(device:string)=>edgeBatchEnabled&&(edgeAll||device===edgePilotDevice);
  const edgeVehicleAllowed=(vehicle:string)=>edgeBatchEnabled&&(edgeAll||vehicle===edgePilotVehicle);
  const edgeArchiveAllowed=(device:string,vehicle:string)=>edgeDeviceAllowed(device)&&edgeVehicleAllowed(vehicle);
  const edgePhoneAllowed=(device:string,scope:{vehicleId:string})=>edgeArchiveAllowed(device,scope.vehicleId);
  const pilotConfig=trustedHost?parsePersonalGpsPilot(env):null;
  const positionPilot=pilotConfig!==null&&env.SCC_PERSONAL_GPS_PILOT_MODE==='position';
  const routeWatchEnabled=trustedHost&&!positionPilot&&env.SCC_OWNER_ROUTE_WATCH_ENABLED==='true'&&(!pilotIntent||pilotConfig!==null);
  const pilot=pilotConfig?personalGpsPilotStores(pilotConfig,createPersonalPhoneLocationStore(guestQuery,'personal',routeWatchEnabled,positionPilot),createOwnerVehicleLocationStore(guestQuery,true),undefined,routeWatchEnabled):null;
  const pilotCredential=pilotConfig?personalGpsPilotCredentialStore(pilotConfig,async(device,digest)=>
    (await guestQuery("select scc.b09_durable_android_credential_route($1::uuid,$2::text,'verify'::text,null::text) as result",[device,digest])).rows[0]?.result):undefined;
  const personalNotifications:PersonalNotifications|undefined=env.SCC_A07_IN_APP_ENABLED==='true'?async (subject,session,vehicle,details)=>{
    const {rows}=await pool.query('SELECT scc.personal_notifications($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    return rows[0]?.result;
  }:undefined;
  const androidDownloadInvitations=trustedHost&&env.SCC_OWNER_ANDROID_DOWNLOAD_ENABLED==='true'?async(subject:string,session:string)=>
    (await pool.query('SELECT scc.android_download_invited_vehicles($1::uuid,$2::uuid) AS result',[subject,session])).rows[0]?.result:undefined;
  const routePush=routeWatchEnabled?createRoutePushTransport(env):undefined;
  const ownerSpeedPush=speedEnabled?createSpeedPushService(env,guestQuery):undefined;
  const ownerStopPush=trustedHost&&!pilotIntent&&env.SCC_OWNER_STATIONARY_ALERTS_ENABLED==='true'?createStopPushService(env,guestQuery):undefined;
  const routineEnabled=edgeBatchEnabled&&env.SCC_GPS_ROUTINE_ROUTE_ENABLED==='true';
  const ownerRoutinePush=routineEnabled?createRoutinePushService(env,guestQuery):undefined;
  const notifyRoutine=ownerRoutinePush?(share:string)=>{void ownerRoutinePush.deliver(share);}:undefined;
  const notifyStop=ownerStopPush?(share:string)=>{void ownerStopPush.deliver(share);}:undefined;
  const notifySpeed=ownerSpeedPush?(share:string)=>{void ownerSpeedPush.deliver(share);}:undefined;
  const contact33=personalGps&&edgeBatchEnabled&&env.SCC_GPS_OFFLINE_QUEUE_ENABLED==='true'
    ?createContact33(env,guestQuery,notifyStop):undefined;
  return {contact33,ownerMaintenanceMileagePush:trustedHost&&!pilotIntent?createMaintenanceMileagePush(env,guestQuery,fetch,()=>pool.waitingCount===0&&(pool.totalCount<2||pool.idleCount>0)):undefined,ownerSpeedPush,ownerStopPush,ownerRoutinePush,routineEnabled,edgeDiagnostics:edgeBatchEnabled?createEdgeDiagnostics(env):undefined,liveDemand:edgeBatchEnabled&&env.SCC_GPS_EDGE_LIVE_ENABLED==='true'?new GpsLiveDemand(Date.now,undefined,edgeVehicleAllowed):undefined,edgeArchiveAllowed,edgeArchive:edgeBatchEnabled&&env.SCC_OWNER_POSITION_HISTORY_ENABLED==='true'?createEdgeArchiveStore(guestQuery,edgeVehicleAllowed,edgeDeviceAllowed,edgeAll?null:edgePilotDevice):undefined,renewalNotice:createRenewalNoticeService(env,guestQuery),homeSharePilotSubject:env.SCC_HOME_SHARE_PILOT_SUBJECT,homeShareQuery:trustedHost&&!pilotIntent&&env.SCC_HOME_SHARE_ENABLED==='true'?guestQuery:undefined,ownerStationaryAlerts:trustedHost&&env.SCC_OWNER_STATIONARY_ALERTS_ENABLED==='true'?createOwnerStationaryAlerts(guestQuery,speedEnabled,env.SCC_OWNER_MISSION_STOPS_ENABLED==='true',routineEnabled):undefined,ownerPositionHistory:trustedHost&&env.SCC_OWNER_POSITION_HISTORY_ENABLED==='true'?createOwnerPositionHistory(companyGrantQuery,edgeBatchEnabled,companyGrantEnabled,edgeVehicleAllowed,env.SCC_GPS_ROUTINE_ROUTE_ENABLED==="true",env.SCC_GPS_COMPANY_ROUTE_COPY_ENABLED==="true"):undefined,historyRoadSuggester,routeSuggester:!pilotIntent&&trustedHost?createRouteSuggester(env):undefined,ownerRoutePush:routePush?{store:createOwnerRoutePush(guestQuery),transport:routePush}:undefined,ownerRouteWatch:routeWatchEnabled?createOwnerRouteWatch(guestQuery):undefined,handoffOwner:trustedHost&&env.SCC_VEHICLE_EVIDENCE_PERMISSIONS_ENABLED==='true'?createHandoffOwnerStore(guestQuery,env.SCC_VEHICLE_EVIDENCE_PHOTOS_ENABLED==='true',parseHandoffPilot(env),env.SCC_COMPANY_ACCESS_GRANTS_ENABLED==='true'&&env.SCC_COMPANY_EVIDENCE_ENABLED==='true'):undefined,androidDownloadInvitations,personalNotifications,personalGuestPhoneLocation:guestEnabled?createPersonalPhoneLocationStore(guestQuery,'personal-guest',env.SCC_OWNER_ROUTE_WATCH_ENABLED==='true',false,edgeBatchEnabled,false,edgePhoneAllowed,speedEnabled,notifySpeed,notifyStop,routineEnabled,notifyRoutine,env.SCC_GPS_OFFLINE_QUEUE_ENABLED==='true'):undefined,personalGuestLocation:guestEnabled?createCompanyDriverLocation(guestQuery,'personal-guest'):undefined,personalOwnerGuestLocation:guestEnabled?createOwnerVehicleLocationStore(guestQuery,false,'personal-guest'):undefined,companyOwnerLocation:!pilotIntent&&trustedHost&&env.SCC_B09_COMPANY_OWNER_LOCATION_ENABLED==='true'?createOwnerVehicleLocationStore(companyGrantQuery,false,'company'):undefined,companyPhoneLocation:!pilotIntent&&trustedHost&&env.SCC_B09_COMPANY_PHONE_LOCATION_ENABLED==='true'&&env.SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED==='true'&&env.SCC_B01_ANDROID_ENABLED!=='true'&&env.SCC_B09_OWNER_TRIAL_ENABLED!=='true'&&env.SCC_B09_ACCOUNT_ENROLL_ENABLED!=='true'?createPersonalPhoneLocationStore(companyGrantQuery,'company',env.SCC_OWNER_ROUTE_WATCH_ENABLED==='true',false,edgeBatchEnabled,companyGrantEnabled,edgePhoneAllowed,speedEnabled,notifySpeed,notifyStop,routineEnabled,notifyRoutine,env.SCC_GPS_OFFLINE_QUEUE_ENABLED==='true'):undefined,companyDriverLocation:!pilotIntent&&trustedHost&&env.SCC_B09_COMPANY_DRIVER_STATUS_ENABLED==='true'?createCompanyDriverLocation(companyGrantQuery):undefined,b09CompanyIntakeEnabled:env.SCC_ENV==='dev'&&env.SCC_B09_COMPANY_INTAKE_ENABLED==='true',driverInvitationLinks:trustedHost&&['dev','production'].includes(env.SCC_ENV??'')?createDriverInvitationLinks(env.SCC_DRIVER_INVITATION_LINKS_MODE,guestQuery,env.SCC_COMPANY_DRIVER_LINKS_ENABLED==='true',env.SCC_DRIVER_INVITATION_DIRECT_ACCEPT_ENABLED==='true'):undefined,b09PersonalDrive:trustedHost?createEmployeeInvitationTrial(env,guestQuery)??(env.SCC_ANDROID_EMPLOYEE_INVITATIONS_ENABLED!=='true'&&env.SCC_ENV==='dev'&&env.SCC_B09_PERSONAL_DRIVE_ENABLED==='true'?createB09PersonalDrive(guestQuery):undefined):undefined,durableDevice:pilotCredential??(!pilotIntent&&trustedHost?createClosedGpsDurableDeviceStore(env,(text,values)=>pool.query(text,values)):undefined),personalPhoneLocation:pilot?.write??(personalGps?createPersonalPhoneLocationStore((text,values)=>pool.query(text,values),'personal',env.SCC_OWNER_ROUTE_WATCH_ENABLED==='true',false,edgeBatchEnabled,false,edgePhoneAllowed,speedEnabled,notifySpeed,notifyStop,routineEnabled,notifyRoutine,env.SCC_GPS_OFFLINE_QUEUE_ENABLED==='true'):undefined),ownerVehicleLocation:pilot?.read??(!pilotIntent&&trustedHost&&env.SCC_OWNER_VEHICLE_LOCATION_ENABLED==='true'?createOwnerVehicleLocationStore(guestQuery,personalGps,guestEnabled?'guest-compatible':'existing'):undefined),b07fleet:env.SCC_ENV==='dev'&&env.SCC_B07_ANSWER_ENABLED==='true'&&env.SCC_B06_REVIEW_ENABLED==='true'&&env.SCC_B05_COST_ENABLED==='true'&&env.SCC_B04_ROUTES_ENABLED==='true'&&env.SCC_B02_VISIBILITY_ENABLED==='true'?createB07FleetStore((text,values)=>pool.query(text,values)):undefined,b07:env.SCC_ENV==='dev'&&env.SCC_B07_ANSWER_ENABLED==='true'&&env.SCC_B06_REVIEW_ENABLED==='true'&&env.SCC_B05_COST_ENABLED==='true'&&env.SCC_B04_ROUTES_ENABLED==='true'&&env.SCC_B02_VISIBILITY_ENABLED==='true'?createB07Store((text,values)=>pool.query(text,values)):undefined,b06:env.SCC_ENV==='dev'&&env.SCC_B06_REVIEW_ENABLED==='true'?createB06Store((text,values)=>pool.query(text,values)):undefined,b05:env.SCC_ENV==='dev'&&env.SCC_B05_COST_ENABLED==='true'?createB05Store((text,values)=>pool.query(text,values)):undefined,b04:env.SCC_ENV==='dev'&&env.SCC_B04_ROUTES_ENABLED==='true'?createB04Store((text,values)=>pool.query(text,values)):undefined,b03:env.SCC_ENV==='dev'&&env.SCC_B03_HISTORY_ENABLED==='true'?createB03Store((text,values)=>pool.query(text,values)):undefined,b02:!pilotIntent&&env.SCC_ENV==='dev'&&env.SCC_B02_VISIBILITY_ENABLED==='true'?createB02Store((text,values)=>pool.query(text,values)):undefined,b01:!pilotIntent&&env.SCC_ENV==='dev'&&env.SCC_B01_ANDROID_ENABLED==='true'?createB01Store((text,values)=>pool.query(text,values)):undefined,accountRights:createAccountRightsService(pool,env.SCC_ACCOUNT_VEHICLE_INTENT_ENABLED==='true',env.SCC_ACCOUNT_STOP_RECORDING_ENABLED==='true',env.SCC_ACCOUNT_DEACTIVATION_ENABLED==='true'),pa03:createPa03Service((text,values)=>pool.query(text,values)),health:async():Promise<DatabaseHealth>=>{
    try {const r=await pool.query('SELECT 1 AS ok');return {status:r.rows[0]?.ok===1?'ready':'unavailable'};}
    catch {return {status:'unavailable'};}
  },
  establishIdentity:async(subject:string,session:string):Promise<AccountIdentity>=>{
   try{const {rows}=await pool.query('SELECT scc.identity_admit($1::uuid,$2::uuid) AS result',[subject,session]);const r=rows[0]?.result;
    if(r?.status==='active'&&typeof r.accountId==='string'&&typeof r.locale==='string'&&typeof r.timezone==='string')return {status:'active',accountId:r.accountId,locale:r.locale,timezone:r.timezone};
    return {status:r?.status==='denied'?'denied':'unavailable'};
   }catch{return {status:'unavailable'};}
  },
  requestAccountControl:async(subject:string,session:string,kind:'export'|'delete'):Promise<AccountRequest>=>{
   try{const {rows}=await pool.query('SELECT scc.identity_account_request($1::uuid,$2::uuid,$3::text) AS result',[subject,session,kind]);const r=rows[0]?.result;
    if(r?.status==='queued'&&typeof r.requestId==='string')return {status:'queued',requestId:r.requestId};
    return {status:r?.status==='denied'?'denied':'unavailable'};
   }catch{return {status:'unavailable'};}
  },fleet:async(subject:string,session:string,payload:unknown):Promise<TransferResult>=>{
   try{const action=(payload as {action?:unknown}|null)?.action;const companyAccess=typeof action==='string'&&['company-staff-set','company-staff-read','company-staff-check','company-driver-issue','company-driver-accept','company-driver-close','company-driver-mine','company-driver-list','company-driver-check'].includes(action);
   if(companyAccess&&env.SCC_COMPANY_ACCESS_GRANTS_ENABLED!=='true')return {status:'denied'};
   if(env.SCC_COMPANY_ACCESS_GRANTS_ENABLED==='true'&&(action==='assign'||(action==='invite'&&(payload as {role?:unknown}).role==='DRIVER')))return {status:'denied'};
   const statement=companyAccess?'SELECT scc.company_access_action($1::uuid,$2::uuid,$3::jsonb) AS result':action==='companyVehicleDetails'||action==='editCompanyVehicleDetails'?'SELECT scc.a17_company_vehicle_details($1::uuid,$2::uuid,$3::jsonb) AS result':action==='vehicles'?'SELECT scc.a17_fleet_vehicle_display($1::uuid,$2::uuid,$3::jsonb) AS result':action==='listOwnerVehicleUses'||action==='listVehicleUses'||action==='linkVehicle'||action==='unlinkVehicle'?'SELECT scc.a17_mixed_vehicle_use($1::uuid,$2::uuid,$3::jsonb) AS result':'SELECT scc.a17_fleet($1::uuid,$2::uuid,$3::jsonb) AS result';const args=[subject,session,JSON.stringify(payload)];let r=(await pool.query(statement,args)).rows[0]?.result;
   // A concurrent identical registration can commit between the native replay lookup and conflict check.
   // Re-evaluate that same request once through the original authenticated function; a true conflict remains a conflict.
   if(action==='register'&&r?.status==='conflict')r=(await pool.query(statement,args)).rows[0]?.result;
   return r?.status==='ready'?r as TransferResult:{status:['invalid','denied','conflict','limit'].includes(r?.status)?r.status:'unavailable'};}catch{return {status:'unavailable'};}
  },partnerIntake:async(subject:string,session:string,payload:unknown):Promise<TransferResult>=>{
   try{const action=(payload as {action?:unknown}|null)?.action;const statement=typeof action==='string'&&['ownerLinkStatus','ownerLinkIssue','ownerLinkRevoke','ownerLinkPreview','ownerLinkClaim'].includes(action)?'SELECT scc.provider_owner_invite_action($1::uuid,$2::uuid,$3::jsonb) AS result':'SELECT scc.a16_intake($1::uuid,$2::uuid,$3::jsonb) AS result';const {rows}=await pool.query(statement,[subject,session,JSON.stringify(payload)]);const r=rows[0]?.result;return r?.status==='ready'?r as TransferResult:{status:['invalid','denied','conflict','limit'].includes(r?.status)?r.status:'unavailable'};}catch{return {status:'unavailable'};}
  },partnerWrite:async(subject:string,session:string,payload:unknown):Promise<TransferResult>=>{
   try{const {rows}=await pool.query('SELECT scc.a16_partner_write($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(payload)]);const r=rows[0]?.result;return r?.status==='ready'?r as TransferResult:{status:['invalid','denied','conflict','limit'].includes(r?.status)?r.status:'unavailable'};}catch{return {status:'unavailable'};}
  },partnerWorkspace:async(subject:string,session:string,payload:unknown):Promise<TransferResult>=>{
   try{const action=(payload as {action?:unknown}|null)?.action;const statement=typeof action==='string'&&['ownerOrgList','providerOrgList','inviteOrg','acceptOrg','revokeOrg'].includes(action)?'SELECT scc.provider_org_action($1::uuid,$2::uuid,$3::jsonb) AS result':typeof action==='string'&&['orgDetail','orgService','orgCompliance'].includes(action)?'SELECT scc.provider_org_vehicle($1::uuid,$2::uuid,$3::jsonb) AS result':(action==='customerRows'||action==='customerFollowup')?'SELECT scc.provider_customer_rows($1::uuid,$2::uuid,$3::jsonb) AS result':'SELECT scc.a16_partner_workspace($1::uuid,$2::uuid,$3::jsonb) AS result';const {rows}=await pool.query(statement,[subject,session,JSON.stringify(payload)]);const r=rows[0]?.result;
    return r?.status==='ready'?r as TransferResult:{status:['invalid','denied','conflict','limit'].includes(r?.status)?r.status:'unavailable'};
   }catch{return {status:'unavailable'};}
  },providerLink:async(subject:string,session:string,payload:unknown):Promise<TransferResult>=>{
   try{const action=(payload as {action?:unknown}|null)?.action;const statement=typeof action==='string'&&['providerShareStatus','providerShareIssue','providerShareRevoke','providerSharePreview','providerShareClaim'].includes(action)?'SELECT scc.owner_provider_share_action($1::uuid,$2::uuid,$3::jsonb) AS result':'SELECT scc.a16_provider_link($1::uuid,$2::uuid,$3::jsonb) AS result';const {rows}=await pool.query(statement,[subject,session,JSON.stringify(payload)]);const r=rows[0]?.result;
    return r?.status==='ready'?r as TransferResult:{status:['invalid','denied','conflict','limit'].includes(r?.status)?r.status:'unavailable'};
   }catch{return {status:'unavailable'};}
  },vehicleTransfer:async(subject:string,session:string,payload:unknown):Promise<TransferResult>=>{
   try{const {rows}=await pool.query('SELECT scc.a15_transfer($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(payload)]);const r=rows[0]?.result;
    if(r?.status==='ready')return r as TransferResult;
    if(r?.status==='blocked')return {status:'blocked',reason:['pending_evidence','private_identifiers','active_external_access'].includes(r.reason)?r.reason:undefined};
    return {status:['invalid','denied','conflict','limit'].includes(r?.status)?r.status:'unavailable'};
   }catch{return {status:'unavailable'};}
  },personalHistory:async(subject:string,session:string,periodId:string|null,includeExpenses:boolean):Promise<LifecycleResult>=>{
   try{const {rows}=await pool.query('SELECT scc.a15_personal_history($1::uuid,$2::uuid,$3::uuid,$4::boolean) AS result',[subject,session,periodId,includeExpenses]);const r=rows[0]?.result;
    if(r?.status==='ready'&&((periodId===null&&Array.isArray(r.periods))||(periodId!==null&&r.periodId===periodId.toLowerCase()&&Array.isArray(r.rows))))return r as LifecycleResult;
    return {status:r?.status==='denied'?'denied':r?.status==='limit'?'limit':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },familyGarage:async(subject:string,session:string,payload:unknown):Promise<FamilyResult>=>{
   try{const {rows}=await pool.query('SELECT scc.a13_family($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(payload)]);const r=rows[0]?.result;
   if(r?.status==='ready'&&Array.isArray(r.incoming)&&Array.isArray(r.shared)&&Array.isArray(r.outgoing))return r as FamilyResult;
   return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':r?.status==='conflict'?'conflict':'unavailable'};}catch{return {status:'unavailable'};}
  },personalGarage:async(subject:string,session:string,action:GarageAction,vehicle:string|null,details:unknown):Promise<GarageResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_garage($1::uuid,$2::uuid,$3::text,$4::uuid,$5::jsonb) AS result',[subject,session,action,vehicle,details===null?null:JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&Array.isArray(r.vehicles))return {status:'ready',garageId:r.garageId??null,selectedVehicleId:r.selectedVehicleId??null,vehicles:r.vehicles,catalog:r.catalog,privateAvailable:!!codec};
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },pendingCapture:async(subject:string,session:string,vehicle:string,details:Record<string,string>):Promise<CaptureResult>=>{
   try{const {rows}=await pool.query('SELECT scc.a14_pending_capture($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);const r=rows[0]?.result;
    if(r?.status==='ready')return r as CaptureResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':r?.status==='conflict'?'conflict':r?.status==='limit'?'limit':'unavailable'};
   }catch{return {status:'unavailable'};}
  },temporaryEvidence:async(subject:string,session:string,vehicle:string,details:Record<string,string>):Promise<EvidenceResult>=>{
   try{const {rows}=await pool.query('SELECT scc.a14_odometer_evidence($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);const r=rows[0]?.result;
    if(r?.status==='ready'&&(r.evidence===null||typeof r.evidence?.id==='string'))return {status:'ready',evidence:r.evidence as EvidenceRow|null};
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':r?.status==='conflict'?'conflict':r?.status==='limit'?'limit':'unavailable'};
   }catch{return {status:'unavailable'};}
  },personalUsage:async(subject:string,session:string,vehicle:string,details:unknown):Promise<UsageResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_usage($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&typeof r.periodId==='string'&&Array.isArray(r.odometer)&&Array.isArray(r.estimates)&&Array.isArray(r.energy)){
     // Estimate is advisory and optional. A missing rollup or failed read must never block actual records.
     if(env.SCC_GPS_MILEAGE_ESTIMATE_ENABLED==='true'&&typeof r.latestActual?.id==='string'){
      try{const v2=env.SCC_GPS_CURRENT_MILEAGE_V2_ENABLED==='true';
       if(v2&&reviewGap&&details!==null&&typeof details==='object'&&'action' in details&&details.action==='list'){
        await reviewGap([subject,session,vehicle,r.periodId,r.latestActual.id]);
       }
       const {rows:estimated}=await pool.query(v2?'SELECT scc.gps_current_mileage_v2($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result':'SELECT scc.gps_mileage_estimate_v1($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid) AS result',[subject,session,vehicle,r.periodId,r.latestActual.id]);
       const e=estimated[0]?.result;
       if(e?.status==='ready'&&(v2?e.policyVersion===2&&e.observedRecordId===r.latestActual.id&&typeof e.approximate==='boolean'&&typeof e.baselineRecordId==='string'&&Number.isSafeInteger(e.baselineKm)&&e.baselineKm>=0:e.baselineRecordId===r.latestActual.id&&e.baselineKm===r.latestActual.valueKm)&&Number.isFinite(e.estimatedKm)&&e.estimatedKm>=e.baselineKm&&Number.isFinite(e.recordedDistanceKm)&&e.recordedDistanceKm>=0)r.gpsEstimate=e;
       else if(e?.status==='unknown')r.gpsEstimate={status:'unknown'};
      }catch{/* Existing actual usage data remains authoritative. */}
     }
     return r as UsageResult;
    }
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },personalAnalytics:async(subject:string,session:string,vehicle:string,details:unknown):Promise<AnalyticsResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_analytics($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&['totals','categories','months','cars','vehicles','distance','fuel','energy','services','serviceCash'].every(k=>Array.isArray(r[k])))return r as AnalyticsResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },personalExpenses:async(subject:string,session:string,vehicle:string,details:unknown):Promise<ExpenseResult>=>{
   try{const {rows}=await pool.query(env.SCC_COMPANY_ACCESS_GRANTS_ENABLED==='true'&&env.SCC_COMPANY_LEDGER_PERMISSIONS_ENABLED==='true'?'SELECT scc.company_scoped_expenses($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result':'SELECT scc.personal_expenses($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&Array.isArray(r.entries)&&Array.isArray(r.totals)&&Array.isArray(r.categories)&&Array.isArray(r.byCategory)&&Array.isArray(r.byVehicle))return r as ExpenseResult;
    if(r?.status!=='denied'&&r?.status!=='invalid')console.warn('A04 expense database result unavailable',{stage:'result_shape'});
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch(e){const code=e&&typeof e==='object'&&'code' in e&&typeof e.code==='string'&&(/^[A-Z0-9]{5}$/.test(e.code)||['ECONNRESET','ECONNREFUSED','ETIMEDOUT','EPIPE','ENOTFOUND'].includes(e.code))?e.code:'unknown';console.warn('A04 expense database unavailable',{stage:'query',code});return {status:'unavailable'};}
  },personalServices:async(subject:string,session:string,vehicle:string,details:unknown):Promise<ServiceResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_services($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&Array.isArray(r.entries)&&Array.isArray(r.eligible)&&Array.isArray(r.tasks))return r as ServiceResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch(e){const code=e&&typeof e==='object'&&'code' in e&&typeof e.code==='string'&&/^[A-Z0-9]{5}$/.test(e.code)?e.code:'unknown';console.warn('A05 service database unavailable',{code});return {status:'unavailable'};}
  },personalMaintenance:async(subject:string,session:string,vehicle:string,details:unknown):Promise<MaintenanceResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_maintenance($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&Array.isArray(r.items)&&Array.isArray(r.documents)&&Array.isArray(r.warranties)&&Array.isArray(r.eligible))return r as MaintenanceResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch(e){const code=e&&typeof e==='object'&&'code' in e&&typeof e.code==='string'&&/^[A-Z0-9]{5}$/.test(e.code)?e.code:'unknown';console.warn('A06 maintenance unavailable',{code});return {status:'unavailable'};}
  },memberOverview:async(subject:string,session:string):Promise<MemberOverviewResult>=>{
   try{const {rows}=await pool.query('SELECT scc.platform_member_overview($1::uuid,$2::uuid) AS result',[subject,session]);return memberOverview(rows[0]?.result);}
   catch{return {status:'unavailable'};}
  },backoffice:async(subject:string,session:string,payload:unknown):Promise<BackofficeResult>=>{
   try{const {rows}=await pool.query('SELECT scc.a09_backoffice($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(payload)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&['OWNER','ADMIN','STAFF'].includes(r.role)&&Array.isArray(r.members))return r as BackofficeResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':r?.status==='conflict'?'conflict':'unavailable'};
   }catch(e){const code=e&&typeof e==='object'&&'code' in e&&typeof e.code==='string'&&/^[0-9A-Z]{5}$/.test(e.code)?e.code:'UNKNOWN';console.warn('A09 backoffice database failure code='+code);return {status:'unavailable'};}
  },affiliateAdmin:async(subject:string,session:string,payload:unknown):Promise<AffiliateResult>=>{
   try{
    const action=payload&&typeof payload==='object'&&!Array.isArray(payload)?(payload as {action?:unknown}).action:undefined;
    let r:any;
    const binding=async(input:unknown)=>{const result=await pool.query('SELECT scc.c01_saved_link_binding($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(input)]);return result.rows[0]?.result;};
    if(action==='c01BindingAccess'||action==='c01RecordSavedLinkTest'||action==='c01BindTestPassed'||action==='c01ReportIncomplete'){
     const outcome=await binding(payload);
     if(outcome?.status!=='ready')return {status:outcome?.status==='denied'?'denied':outcome?.status==='invalid'?'invalid':outcome?.status==='conflict'?'conflict':'unavailable'};
     if(action==='c01BindingAccess'||action==='c01RecordSavedLinkTest')return {status:'ready',accounts:[],offers:[],links:[],observations:[],activationEnabled:false,payoutEnabled:false};
     const listed=await pool.query('SELECT scc.a11_central_admin($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify({action:'list'})]);
     r=listed.rows[0]?.result;
    }else if(action==='c01SavedUrlDraft'||action==='c01ConfirmSavedAlias'){
     const sql=action==='c01ConfirmSavedAlias'?'SELECT scc.c01_confirm_saved_alias($1::uuid,$2::uuid,$3::jsonb) AS result':'SELECT scc.c01_save_saved_url_affiliate_draft($1::uuid,$2::uuid,$3::jsonb) AS result';
     const saved=await pool.query(sql,[subject,session,JSON.stringify(payload)]);
     const outcome=saved.rows[0]?.result;
     if(outcome?.status!=='ready')return {status:outcome?.status==='denied'?'denied':outcome?.status==='invalid'?'invalid':outcome?.status==='conflict'?'conflict':'unavailable'};
     const listed=await pool.query('SELECT scc.a11_central_admin($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify({action:'list'})]);
     r=listed.rows[0]?.result;
    }else{
     const listed=await pool.query('SELECT scc.a11_central_admin($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(payload)]);
     r=listed.rows[0]?.result;
    }
    if(r?.status!=='ready'||!Array.isArray(r.accounts)||!Array.isArray(r.offers)||!Array.isArray(r.links)||!Array.isArray(r.observations)||r.activationEnabled!==false||r.payoutEnabled!==false)return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':r?.status==='conflict'?'conflict':'unavailable'};
    if(action==='list'||action==='c01SavedUrlDraft'||action==='c01ConfirmSavedAlias'||action==='c01SavedListingDraft'){
     const draftRead=await pool.query('SELECT scc.c01_saved_url_affiliate_drafts($1::uuid,$2::uuid) AS result',[subject,session]);
     const draftResult=draftRead.rows[0]?.result;
     if(draftResult?.status!=='ready'||!Array.isArray(draftResult.drafts))return {status:draftResult?.status==='denied'?'denied':'unavailable'};
     const bySource=new Map<string,string>();
     for(const draft of draftResult.drafts){if(draft&&typeof draft.sourceUrl==='string'&&typeof draft.affiliateUrl==='string')bySource.set(draft.sourceUrl,draft.affiliateUrl);}
     if(Array.isArray(r.c01UnlinkedRows))r.c01UnlinkedRows=r.c01UnlinkedRows.map((row:unknown)=>row&&typeof row==='object'&&!Array.isArray(row)?{...(row as Record<string,unknown>),draftAffiliateUrl:typeof (row as Record<string,unknown>).originalUrl==='string'?bySource.get((row as Record<string,string>).originalUrl)??null:null}:row);
    }
    if(action==='list'||action==='c01BindTestPassed'||action==='c01ReportIncomplete'){
     const bindingQueue=await binding({action:'c01BindingList',offset:action==='list'?(payload as {c01Offset?:unknown}).c01Offset:0});
     if(bindingQueue?.status!=='ready'||!Array.isArray(bindingQueue.rows))return {status:'unavailable'};
     r.bindingQueue=bindingQueue;
    }
    return r as AffiliateResult;
   }catch{return {status:'unavailable'};}
  },catalogOffers:async(subject:string,session:string,payload:unknown):Promise<SavedResult>=>{
   try{const {rows}=await pool.query('SELECT scc.a10_catalog_offers($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(payload)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&Array.isArray(r.items))return r as SavedResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':r?.status==='conflict'?'conflict':'unavailable'};
   }catch{return {status:'unavailable'};}
  },savedProducts:async(subject:string,session:string,payload:unknown):Promise<SavedResult>=>{
   try{const {rows}=await pool.query('SELECT scc.a11_saved_products($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(payload)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&Array.isArray(r.items))return r as SavedResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':r?.status==='conflict'?'conflict':r?.status==='limit'?'limit':'unavailable'};
   }catch{return {status:'unavailable'};}
  },curatedProducts:async(subject:string,session:string,payload:unknown):Promise<CuratedResult>=>{
   try{const {rows}=await pool.query('SELECT scc.curated_products($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(payload)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&Array.isArray(r.items)&&Array.isArray(r.categories)&&typeof r.truncated==='boolean')return r as CuratedResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':r?.status==='conflict'?'conflict':'unavailable'};
   }catch{return {status:'unavailable'};}
  },productMatches:async(subject:string,session:string,vehicle:string,details:unknown):Promise<ProductMatchResult>=>{
   try{const {rows}=await pool.query('SELECT scc.personal_product_matches($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(details)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'&&r.vehicleId===vehicle.toLowerCase()&&typeof r.periodId==='string'&&typeof r.category==='string'&&typeof r.variantKnown==='boolean'&&typeof r.truncated==='boolean'&&Array.isArray(r.matches)&&Array.isArray(r.requirements))return r as ProductMatchResult;
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },vehicleIdentifiers:async(subject:string,session:string,vehicle:string,action:'read'|'write',details:unknown):Promise<IdentifierResult>=>{
   if(!codec)return {status:'unavailable'};
   const id=vehicle.toLowerCase();
   try{
    let payload:null|{registrationCiphertext:string|null;vinCiphertext:string|null;keyVersion:string}=null;
    if(action==='write'){
     const parsed=parseIdentifierPayload(details);if(!parsed)return {status:'invalid'};
     payload={registrationCiphertext:codec.encrypt(id,'registration',parsed.registration),vinCiphertext:codec.encrypt(id,'vin',parsed.vin),keyVersion:'v1'};
    }
    const {rows}=await pool.query('SELECT scc.personal_vehicle_identifiers($1::uuid,$2::uuid,$3::uuid,$4::text,$5::jsonb) AS result',[subject,session,id,action,payload===null?null:JSON.stringify(payload)]);
    const r=rows[0]?.result;
    if(r?.status==='ready'){
     if((r.registrationCiphertext!==null||r.vinCiphertext!==null)&&r.keyVersion!=='v1')return {status:'unavailable'};
     return {status:'ready',registration:codec.decrypt(id,'registration',r.registrationCiphertext),vin:codec.decrypt(id,'vin',r.vinCiphertext)};
    }
    return {status:r?.status==='denied'?'denied':r?.status==='invalid'?'invalid':'unavailable'};
   }catch{return {status:'unavailable'};}
  },close:async()=>{await pool.end();}};
}
