import {handleMaintenanceMileagePush,type MaintenanceMileagePush} from './maintenance-mileage-push.js';
import type {GpsLiveDemand} from './gps-live-demand.js';
import type {EdgeDiagnostics} from './gps-edge-diagnostics.js';
import {handleEdgeArchive,type EdgeArchiveStore} from './edge-archive-history.js';
import {handleHomeShareHandoff,type HomeShareQuery} from './home-share-handoff.js';
import {readHandoffPhotoBody} from './vehicle-handoff-photo.js';
import {handleHandoffOwner,type HandoffOwnerStore} from './vehicle-handoff-owner.js';
import {blockedCompanyIntake,projectCompanyIntake} from './b09-company-intake-gate.js';
import {handleDriverInvitationLinks,handleB09PersonalDrive,type B09PersonalDrive} from './b09-personal-drive.js';
import {handlePersonalPhoneLocation,type PersonalPhoneLocationStore} from './personal-phone-location.js';
import {handlePersonalNotifications,type PersonalNotifications} from './personal-notifications.js';
import {handleCompanyDriverLocation,type CompanyDriverLocation} from './company-driver-location.js';
import {handleDurableDevice,type DurableDeviceStore} from './b09-durable-device.js';
import {handleOwnerVehicleLocation,type OwnerVehicleLocation} from './owner-vehicle-location.js';
import type {RouteSuggester} from './route-suggestion.js';
import {handleOwnerPositionHistory,type OwnerPositionHistory} from './owner-position-history.js';
import {handleOwnerStationaryAlerts,type OwnerStationaryAlerts} from './owner-stationary-alerts.js';
import {handleOwnerSpeedPush,type OwnerSpeedPush} from './owner-speed-push.js';
import {handleOwnerStopPush,type OwnerStopPush} from './owner-stop-push.js';
import {handleOwnerRoutinePush,type OwnerRoutinePush} from './owner-routine-push.js';
import {handleOwnerRoutePush,type OwnerRoutePushService} from './owner-route-push.js';
import {handleOwnerRouteWatch,type OwnerRouteWatch} from './owner-route-watch.js';
import {handleB07Fleet,type B07FleetStore} from './b07-fleet-route.js';
import {handleB07,type B07Store} from './b07-answer-route.js';
import {handleB06,type B06Store} from './b06-review-route.js';
import {handleB05,type B05Store} from './b05-cost-route.js';
import {handleB04,type B04Store} from './b04-operations-route.js';
import {handleB03,type B03Store} from './b03-history-route.js';
import {handleB02,type B02Store} from './b02-visibility.js';
import {handleB01,type B01Store} from './b01-android.js';
import {handleAccountRightsRoute,type AccountRightsService} from './account-rights-route.js';
import {handlePa03,type Pa03Service} from './platform-support.js';
import type {CaptureService} from './pending-capture.js';
import {createServer,type IncomingMessage,type ServerResponse} from 'node:http';
import {applySecurityHeaders,parseCorsOrigins} from './http-security.js';
import {createRequestAdmission} from './request-admission.js';
import {handleOwnerAndroidDownload,type InvitedAndroidVehicles} from './owner-android-download.js';
import {shopeeAffiliateProbeUrl,testShopeeAffiliateLink} from './affiliate-link-probe.js';
import {handleRenewalNotice,type RenewalNoticeService} from './renewal-notice.js';
import {commercePushEndpoint,deliverCommerceNotices,type CommercePushTransport} from './commerce-owner-push.js';
import type {Identity} from './identity.js';
import type {EvidenceService} from './temporary-evidence.js';
import type {AccountIdentity,AccountRequest,DatabaseHealth,GarageAction,GarageResult,IdentifierResult,UsageResult,AnalyticsResult,ExpenseResult,ServiceResult,MaintenanceResult,ProductMatchResult,CuratedResult,BackofficeResult,MemberOverviewResult,SavedResult,AffiliateResult,FamilyResult,LifecycleResult,TransferResult} from './database.js';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
async function readGarageBody(req:import('node:http').IncomingMessage,maxBytes=8192):Promise<{vehicleId:string;details:unknown}|null>{
 try{
  if(!/^application\/json(?:;|$)/i.test(req.headers['content-type']??''))return null;
  const chunks:Buffer[]=[];let size=0;
  for await(const chunk of req){const b=Buffer.isBuffer(chunk)?chunk:Buffer.from(chunk);size+=b.length;if(size>maxBytes)return null;chunks.push(b);}
  const data=JSON.parse(Buffer.concat(chunks).toString('utf8'));
  if(!data||Array.isArray(data)||typeof data!=='object'||Object.keys(data).some(k=>!['vehicleId','details'].includes(k))||typeof data.vehicleId!=='string'||!uuid.test(data.vehicleId))return null;
  return {vehicleId:data.vehicleId,details:data.details??null};
 }catch{return null;}
}
async function readCuratedBody(req:import('node:http').IncomingMessage):Promise<Record<string,unknown>|null>{
 try{if(!/^application\/json(?:;|$)/i.test(req.headers['content-type']??''))return null;
 const chunks:Buffer[]=[];let size=0;for await(const chunk of req){const b=Buffer.isBuffer(chunk)?chunk:Buffer.from(chunk);size+=b.length;if(size>16384)return null;chunks.push(b);}
 const data=JSON.parse(Buffer.concat(chunks).toString('utf8'));return data&&typeof data==='object'&&!Array.isArray(data)?data:null;}catch{return null;}
}
export function createApi(db:{contact33?:import('./contact33.js').Contact33;parkedSandbox?:import('./parked-sandbox.js').ParkedSandbox;edgeDiagnostics?:EdgeDiagnostics;liveDemand?:GpsLiveDemand;renewalNotice?:RenewalNoticeService;ownerMaintenanceMileagePush?:MaintenanceMileagePush;homeShareQuery?:HomeShareQuery;homeSharePilotSubject?:string;edgeArchiveAllowed?:(device:string,vehicle:string)=>boolean;edgeArchive?:EdgeArchiveStore;historyRoadSuggester?:RouteSuggester;routeSuggester?:RouteSuggester;ownerRoutePush?:OwnerRoutePushService;ownerRouteWatch?:OwnerRouteWatch;ownerPositionHistory?:OwnerPositionHistory;ownerStationaryAlerts?:OwnerStationaryAlerts;ownerSpeedPush?:OwnerSpeedPush;ownerStopPush?:OwnerStopPush;ownerRoutinePush?:OwnerRoutinePush;routineEnabled?:boolean;handoffOwner?:HandoffOwnerStore;ownerAndroidApk?:Buffer;androidDownloadInvitations?:InvitedAndroidVehicles;personalNotifications?:PersonalNotifications;personalGuestPhoneLocation?:PersonalPhoneLocationStore;personalGuestLocation?:CompanyDriverLocation;personalOwnerGuestLocation?:OwnerVehicleLocation;companyOwnerLocation?:OwnerVehicleLocation;companyPhoneLocation?:PersonalPhoneLocationStore;companyDriverLocation?:CompanyDriverLocation;b09PersonalDrive?:B09PersonalDrive;driverInvitationLinks?:B09PersonalDrive;b09CompanyIntakeEnabled?:boolean;durableDevice?:DurableDeviceStore;personalPhoneLocation?:PersonalPhoneLocationStore;ownerVehicleLocation?:OwnerVehicleLocation;b07fleet?:B07FleetStore;b07?:B07Store;b06?:B06Store;b05?:B05Store;b04?:B04Store;b03?:B03Store;b02?:B02Store;b01?:B01Store;accountRights?:AccountRightsService;pa03?:Pa03Service;health:()=>Promise<DatabaseHealth>;establishIdentity?:(subject:string,session:string)=>Promise<AccountIdentity>;requestAccountControl?:(subject:string,session:string,kind:'export'|'delete')=>Promise<AccountRequest>;fleet?:(subject:string,session:string,payload:unknown)=>Promise<TransferResult>;partnerIntake?:(subject:string,session:string,payload:unknown)=>Promise<TransferResult>;partnerWrite?:(subject:string,session:string,payload:unknown)=>Promise<TransferResult>;partnerWorkspace?:(subject:string,session:string,payload:unknown)=>Promise<TransferResult>;providerLink?:(subject:string,session:string,payload:unknown)=>Promise<TransferResult>;vehicleTransfer?:(subject:string,session:string,payload:unknown)=>Promise<TransferResult>;personalHistory?:(subject:string,session:string,periodId:string|null,includeExpenses:boolean)=>Promise<LifecycleResult>;familyGarage?:(subject:string,session:string,payload:unknown)=>Promise<FamilyResult>;personalGarage?:(subject:string,session:string,action:GarageAction,vehicle:string|null,details:unknown)=>Promise<GarageResult>;personalUsage?:(subject:string,session:string,vehicle:string,details:unknown)=>Promise<UsageResult>;personalAnalytics?:(subject:string,session:string,vehicle:string,details:unknown)=>Promise<AnalyticsResult>;personalExpenses?:(subject:string,session:string,vehicle:string,details:unknown)=>Promise<ExpenseResult>;personalServices?:(subject:string,session:string,vehicle:string,details:unknown)=>Promise<ServiceResult>;personalMaintenance?:(subject:string,session:string,vehicle:string,details:unknown)=>Promise<MaintenanceResult>;memberOverview?:(subject:string,session:string)=>Promise<MemberOverviewResult>;backoffice?:(subject:string,session:string,payload:unknown)=>Promise<BackofficeResult>;affiliateAdmin?:(subject:string,session:string,payload:unknown)=>Promise<AffiliateResult>;catalogOffers?:(subject:string,session:string,payload:unknown)=>Promise<SavedResult>;savedProducts?:(subject:string,session:string,payload:unknown)=>Promise<SavedResult>;curatedProducts?:(subject:string,session:string,payload:unknown)=>Promise<CuratedResult>;productMatches?:(subject:string,session:string,vehicle:string,details:unknown)=>Promise<ProductMatchResult>;vehicleIdentifiers?:(subject:string,session:string,vehicle:string,action:'read'|'write',details:unknown)=>Promise<IdentifierResult>},revision:string,identity?:Identity,evidence?:EvidenceService,capture?:CaptureService,push?:CommercePushTransport, probeAffiliateLink:(url:string,sourceUrl:string)=>Promise<boolean>=(url,sourceUrl)=>testShopeeAffiliateLink(url,fetch,sourceUrl)) {
 if(identity&&db.accountRights?.disable)identity=db.accountRights.disable.wrap(identity);
 const admission=createRequestAdmission();
 // Even if injected accidentally, the test-only in-memory adapter cannot be activated by a client.
 const parked=process.env.NODE_ENV==='test'?db.parkedSandbox:undefined;
 const cors=parseCorsOrigins(process.env.SCC_CORS_ORIGINS);
 const handle=async(req:IncomingMessage,res:ServerResponse)=>{
  if(applySecurityHeaders(req,res,cors)==='preflight')return;
  const home=req.url==='/api/b09/home-share/context'?'context':req.url==='/api/b09/home-share/issue'?'issue':req.url==='/api/b09/home-share/claim'?'claim':null;
  if(home){await handleHomeShareHandoff(req,res,home,identity,db.homeShareQuery,readCuratedBody,db.homeSharePilotSubject,undefined,undefined,db.edgeArchiveAllowed,db.routineEnabled);return;}
  if(await handleOwnerAndroidDownload(req,res,identity,db.personalGarage,db.fleet,db.ownerAndroidApk,readCuratedBody,db.androidDownloadInvitations,db.homeShareQuery))return;
  if(await handleRenewalNotice(req,res,identity,db.renewalNotice,readCuratedBody))return;
  if(await handleMaintenanceMileagePush(req,res,identity,db.ownerMaintenanceMileagePush,readCuratedBody))return;
  if(await handlePersonalNotifications(req,res,identity,db.personalNotifications,readCuratedBody))return;
  if(await handleCompanyDriverLocation(req,res,identity,db.companyDriverLocation,readCuratedBody))return;
  if(await handleCompanyDriverLocation(req,res,identity,db.personalGuestLocation,readCuratedBody,'personal-guest'))return;
  if(await handleDurableDevice(req,res,db.durableDevice,readCuratedBody,identity))return;
  if(await handleEdgeArchive(req,res,identity,db.edgeArchive,readCuratedBody))return;
  if(await handlePersonalPhoneLocation(req,res,db.personalPhoneLocation,readCuratedBody,'personal',db.liveDemand,db.edgeDiagnostics,parked,db.contact33))return;
  if(await handlePersonalPhoneLocation(req,res,db.companyPhoneLocation,readCuratedBody,'company',db.liveDemand,db.edgeDiagnostics,parked))return;
  if(await handlePersonalPhoneLocation(req,res,db.personalGuestPhoneLocation,readCuratedBody,'personal-guest',db.liveDemand,db.edgeDiagnostics,parked))return;
  if(await handleOwnerRoutePush(req,res,identity,db.ownerRoutePush,readCuratedBody))return;
  if(await handleOwnerRouteWatch(req,res,identity,db.ownerRouteWatch,readCuratedBody,db.routeSuggester))return;
  if(await handleOwnerSpeedPush(req,res,identity,db.ownerSpeedPush,readCuratedBody))return;
  if(await handleOwnerStopPush(req,res,identity,db.ownerStopPush,readCuratedBody))return;
  if(await handleOwnerRoutinePush(req,res,identity,db.ownerRoutinePush,readCuratedBody))return;
  if(await handleOwnerStationaryAlerts(req,res,identity,db.ownerStationaryAlerts,readCuratedBody))return;
  if(await handleOwnerPositionHistory(req,res,identity,db.ownerPositionHistory,readCuratedBody,db.historyRoadSuggester))return;
  if(await handleOwnerVehicleLocation(req,res,identity,db.ownerVehicleLocation,readCuratedBody,'existing',db.liveDemand,parked,db.contact33))return;
  if(await handleOwnerVehicleLocation(req,res,identity,db.companyOwnerLocation,readCuratedBody,'company',db.liveDemand,parked))return;
  if(await handleOwnerVehicleLocation(req,res,identity,db.personalOwnerGuestLocation,readCuratedBody,'personal-guest',db.liveDemand,parked))return;
  if(await handleB07Fleet(req,res,identity,db.b07fleet,readCuratedBody))return;
  if(await handleB07(req,res,identity,db.b07,readCuratedBody))return;
  if(await handleB06(req,res,identity,db.b06,readCuratedBody))return;
  if(await handleB05(req,res,identity,db.b05,readCuratedBody))return;
  if(await handleB04(req,res,identity,db.b04,readCuratedBody))return;
  if(await handleB03(req,res,identity,db.b03,readCuratedBody))return;
  if(await handleB02(req,res,identity,db.b02,readCuratedBody))return;
  if(await handleHandoffOwner(req,res,identity,db.handoffOwner,req.url==='/api/vehicles/evidence-photos'?readHandoffPhotoBody:readCuratedBody))return;
  if(await handleDriverInvitationLinks(req,res,identity,db.driverInvitationLinks,readCuratedBody))return;
  if(await handleB09PersonalDrive(req,res,identity,db.b09PersonalDrive,readCuratedBody))return;
  if(await handleB01(req,res,identity,db.b01,readCuratedBody))return;
  if(await handleAccountRightsRoute(req,res,identity,db.accountRights,readCuratedBody))return;
  if(await handlePa03(req,res,identity,db.pa03))return;
  res.setHeader('Content-Type','application/json; charset=utf-8');
  res.setHeader('Cache-Control','no-store');
  res.setHeader('X-Content-Type-Options','nosniff');
  const send=(code:number,data:unknown)=>{res.writeHead(code);res.end(JSON.stringify(data));};
  const path=req.url?.split('?')[0];
  const identityMutation=path==='/api/identity/session'||path==='/api/identity/requests/export'||path==='/api/identity/requests/delete';
  const garageAction:GarageAction|undefined=path==='/api/garage'? 'list':path==='/api/garage/vehicles/create'?'create':path==='/api/garage/vehicles/edit'?'edit':path==='/api/garage/vehicles/select'?'select':path==='/api/garage/vehicles/archive'?'archive':path==='/api/garage/vehicles/restore'?'restore':undefined;
  const identifierAction=path==='/api/garage/identifiers/read'?'read':path==='/api/garage/identifiers/write'?'write':undefined;
  const usageAction=path==='/api/usage/list'||path==='/api/usage/record';
  const evidenceAction=path==='/api/evidence/odometer'||path==='/api/evidence/capture';
  const analyticsAction=path==='/api/analytics/list';
  const expenseAction=path==='/api/expenses/list'||path==='/api/expenses/record';
  const serviceAction=path==='/api/services/list'||path==='/api/services/record'||path==='/api/services/eligible-payments';
  const maintenanceAction=path==='/api/maintenance/list'||path==='/api/maintenance/record';
  const productMatchAction=path==='/api/parts/match';
  const offerAction=path==='/api/catalog/offers';
  const savedAction=path==='/api/saved-products';
  const curatedAction=path==='/api/catalog/curated';
  const familyAction=path==='/api/family';
  const lifecycleAction=path==='/api/lifecycle/history';
  const transferAction=path==='/api/lifecycle/transfer';
   const fleetAction=path==='/api/fleet/workspace';
   const partnerWorkspaceAction=path==='/api/partners/workspace';
   const partnerLinkAction=path==='/api/partners/links';
   const partnerIntakeAction=path==='/api/partners/intake';
   const partnerWriteAction=path==='/api/partners/write';
  const backofficeAction=path==='/api/admin/team';
  const affiliateAction=path==='/api/admin/affiliate';
  if((identityMutation||identifierAction||usageAction||evidenceAction||analyticsAction||expenseAction||serviceAction||maintenanceAction||productMatchAction||offerAction||savedAction||curatedAction||backofficeAction||affiliateAction||familyAction||lifecycleAction||transferAction||fleetAction||partnerWorkspaceAction||partnerLinkAction||partnerIntakeAction||partnerWriteAction||(garageAction&&garageAction!=='list'))?req.method!=='POST':req.method!=='GET')return send(405,{error:'method_not_allowed'});
  if(identityMutation&&(req.headers['transfer-encoding']||Number(req.headers['content-length']??0)!==0))return send(400,{error:'unexpected_request_body'});
  if(path==='/api/health/live')return send(200,{status:'live',service:'smartcarconnect-api',revision});
  if(path==='/api/health/ready'){
    const result=await db.health().catch(()=>({status:'unavailable'} as const));
    return send(result.status==='ready'?200:503,{status:result.status,service:'smartcarconnect-api',revision});
  }
  if(path==='/api/identity/config'){
    const config=identity?.config();return config?send(200,config):send(503,{error:'identity_unconfigured'});
  }
  if(serviceAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readGarageBody(req,65536);
    if(!body||!body.details||typeof body.details!=='object'||Array.isArray(body.details))return send(400,{error:'invalid_service'});
    if((body.details as Record<string,unknown>).action!==(path==='/api/services/list'?'list':path==='/api/services/eligible-payments'?'eligiblePayments':'record'))return send(400,{error:'invalid_service'});
    const result=await db.personalServices?.(verified.subject,verified.sessionId,body.vehicleId,body.details);
    if(!result||result.status==='unavailable')return send(503,{error:'services_unavailable'});
    if(result.status==='denied')return send(403,{error:'service_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_service'});
    return send(200,result);
  }
  if(fleetAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readCuratedBody(req);if(!body)return send(400,{error:'invalid_fleet'});
    const result=await db.fleet?.(verified.subject,verified.sessionId,body);
    if(!result||result.status==='unavailable')return send(503,{error:'fleet_unavailable'});
    if(result.status==='denied')return send(403,{error:'fleet_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_fleet'});
    if(result.status!=='ready')return send(409,{error:'fleet_conflict'});
    return send(200,result);
  }
  if(partnerWorkspaceAction||partnerLinkAction||partnerIntakeAction||partnerWriteAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readCuratedBody(req);if(!body)return send(400,{error:'invalid_partner'});
    if(partnerIntakeAction&&blockedCompanyIntake(db.b09CompanyIntakeEnabled===true,body))return send(403,{error:'partner_denied'});
    const result=partnerIntakeAction?await db.partnerIntake?.(verified.subject,verified.sessionId,body):partnerWriteAction?await db.partnerWrite?.(verified.subject,verified.sessionId,body):partnerWorkspaceAction?await db.partnerWorkspace?.(verified.subject,verified.sessionId,body):await db.providerLink?.(verified.subject,verified.sessionId,body);
    if(!result||result.status==='unavailable')return send(503,{error:'partner_unavailable'});
    if(result.status==='denied')return send(403,{error:'partner_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_partner'});
    if(result.status!=='ready')return send(409,{error:'partner_conflict'});
    if(partnerWorkspaceAction&&body.action==='customerRows'&&!db.renewalNotice&&Array.isArray(result.rows)){for(const row of result.rows){if(row&&typeof row==='object')delete row.renewalNotices;}}
    return send(200,partnerIntakeAction?projectCompanyIntake(db.b09CompanyIntakeEnabled===true,body.action,result):result);
  }
  if(transferAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readCuratedBody(req);if(!body)return send(400,{error:'invalid_transfer'});
    const result=await db.vehicleTransfer?.(verified.subject,verified.sessionId,body);
    if(!result||result.status==='unavailable')return send(503,{error:'transfer_unavailable'});
    if(result.status==='denied')return send(403,{error:'transfer_denied'});
    if(result.status==='blocked')return send(409,{error:'transfer_blocked',reason:result.reason});
    if(result.status==='conflict'||result.status==='limit')return send(409,{error:'transfer_conflict'});
    if(result.status==='invalid')return send(400,{error:'invalid_transfer'});
    return send(200,result);
  }
  if(lifecycleAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readCuratedBody(req);
    if(!body||Object.keys(body).some(k=>!['periodId','includeExpenses'].includes(k))||(body.periodId!==undefined&&body.periodId!==null&&(typeof body.periodId!=='string'||!uuid.test(body.periodId)))||(body.includeExpenses!==undefined&&typeof body.includeExpenses!=='boolean'))return send(400,{error:'invalid_history'});
    const result=await db.personalHistory?.(verified.subject,verified.sessionId,typeof body.periodId==='string'?body.periodId:null,body.includeExpenses===true);
    if(!result||result.status==='unavailable')return send(503,{error:'history_unavailable'});
    if(result.status==='denied')return send(403,{error:'history_denied'});
    if(result.status==='limit')return send(409,{error:'history_limit'});
    if(result.status==='invalid')return send(400,{error:'invalid_history'});
    return send(200,result);
  }
  if(familyAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readCuratedBody(req);if(!body)return send(400,{error:'invalid_family'});
    const result=await db.familyGarage?.(verified.subject,verified.sessionId,body);
    if(!result||result.status==='unavailable')return send(503,{error:'family_unavailable'});
    if(result.status==='denied')return send(403,{error:'family_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_family'});
    if(result.status==='conflict')return send(409,{error:'family_conflict'});
    return send(200,result);
  }
  if(path==='/api/admin/member-overview'){
    if(req.headers['transfer-encoding']||Number(req.headers['content-length']??0)!==0||req.url!=='/api/admin/member-overview')return send(400,{error:'invalid_overview'});
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const result=await db.memberOverview?.(verified.subject,verified.sessionId);
    if(!result||result.status==='unavailable')return send(503,{error:'overview_unavailable'});
    if(result.status==='denied')return send(403,{error:'overview_denied'});
    return send(200,result);
  }
  if(backofficeAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readCuratedBody(req);if(!body)return send(400,{error:'invalid_team'});
    const result=await db.backoffice?.(verified.subject,verified.sessionId,body);
    if(!result||result.status==='unavailable')return send(503,{error:'team_unavailable'});
    if(result.status==='denied')return send(403,{error:'team_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_team'});
    if(result.status==='conflict')return send(409,{error:'team_conflict'});
    return send(200,result);
  }
  if(affiliateAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readCuratedBody(req);if(!body)return send(400,{error:'invalid_affiliate'});
    // Owner opt-in. Internal claim data never leaves the API.
    if(['pushStatus','pushRegister','pushRevoke','pushRetry'].includes(String(body.action))){
      const action=String(body.action);
      if(Object.keys(body).some(k=>!['action','endpoint'].includes(k)))return send(400,{error:'invalid_push'});
      const endpoint=body.endpoint===undefined?undefined:commercePushEndpoint(body.endpoint);
      if((body.endpoint!==undefined&&!endpoint)||(['pushRegister','pushRevoke'].includes(action)&&!endpoint))return send(400,{error:'invalid_push'});
      if(['pushRegister','pushRetry'].includes(action)&&!push)return send(503,{error:'push_unavailable'});
      const r=await db.affiliateAdmin?.(verified.subject,verified.sessionId,{action,endpoint,vapidKey:push?.publicKey});
      if(!r||r.status==='unavailable')return send(503,{error:'push_unavailable'});
      if(r.status==='denied')return send(403,{error:'push_denied'});
      if(r.status!=='ready')return send(r.status==='conflict'?409:400,{error:'push_conflict'});
      if(action==='pushRetry'&&push)await deliverCommerceNotices(push,r,(claimId,result)=>db.affiliateAdmin!(verified.subject,verified.sessionId,{action:'pushOwnerFinish',claimId,result}));
      return send(200,{status:'ready',available:!!push,publicKey:push?.publicKey??null,registered:(r as {registered?:unknown}).registered===true});
    }
    if(body.action==='c01ReportIncomplete'){
      if(Object.keys(body).some(k=>!['action','id','sourceUrl'].includes(k))||typeof body.id!=='string'||!uuid.test(body.id)||typeof body.sourceUrl!=='string'||!body.sourceUrl||body.sourceUrl.length>2048)return send(400,{error:'invalid_affiliate'});
      const reported=await db.affiliateAdmin?.(verified.subject,verified.sessionId,body);
      if(!reported||reported.status==='unavailable')return send(503,{error:'affiliate_unavailable'});
      if(reported.status!=='ready')return send(reported.status==='denied'?403:409,{error:'affiliate_report_conflict'});
      return send(200,reported);
    }
    if(body.action==='c01TestSavedLink'||body.action==='c01SaveTestedLink'){
      if(Object.keys(body).some(k=>!['action','requestId','sourceUrl','affiliateUrl'].includes(k))||typeof body.requestId!=='string'||!uuid.test(body.requestId)||typeof body.sourceUrl!=='string'||body.sourceUrl.length>2048||typeof body.affiliateUrl!=='string'||!shopeeAffiliateProbeUrl(body.affiliateUrl))return send(400,{error:'invalid_affiliate'});
      if(body.action==='c01TestSavedLink'){
       const admission=await db.affiliateAdmin?.(verified.subject,verified.sessionId,{action:'c01BindingAccess',sourceUrl:body.sourceUrl});
       if(!admission||admission.status==='unavailable')return send(503,{error:'affiliate_unavailable'});
       if(admission.status==='denied')return send(403,{error:'affiliate_denied'});
       if(admission.status!=='ready')return send(400,{error:'invalid_affiliate'});
       if(!await probeAffiliateLink(body.affiliateUrl,body.sourceUrl))return send(422,{error:'affiliate_link_test_failed'});
       const proof=await db.affiliateAdmin?.(verified.subject,verified.sessionId,{...body,action:'c01RecordSavedLinkTest'});
       if(!proof||proof.status==='unavailable')return send(503,{error:'affiliate_unavailable'});
       if(proof.status!=='ready')return send(proof.status==='denied'?403:409,{error:'affiliate_test_conflict'});
       return send(200,{status:'ready',testId:body.requestId});
      }
      const bound=await db.affiliateAdmin?.(verified.subject,verified.sessionId,{...body,action:'c01BindTestPassed'});
      if(!bound||bound.status==='unavailable')return send(503,{error:'affiliate_unavailable'});
      if(bound.status!=='ready')return send(bound.status==='denied'?403:409,{error:'affiliate_binding_failed'});
      return send(200,bound);
    }
    // Bookmark-only commerce: reject old clients before invoking a native write.
    if(['publicListing','taskDraft'].includes(String(body.action)))return send(410,{error:'public_listing_retired'});
    if(!['list','draftAccount','draftLink','retireLink','c01SavedListingDraft','c01SavedUrlDraft','c01ConfirmSavedAlias','centralCategoryCreate','centralGroupCategory','comparisonGroupCreate','comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable'].includes(typeof body.action==='string'?body.action:''))return send(400,{error:'invalid_affiliate'});
    const result=await db.affiliateAdmin?.(verified.subject,verified.sessionId,body);
    if(!result||result.status==='unavailable')return send(503,{error:'affiliate_unavailable'});
    if(result.status==='denied')return send(403,{error:'affiliate_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_affiliate'});
    if(result.status==='conflict')return send(409,{error:'affiliate_conflict'});
    return send(200,result);
  }
  if(offerAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readCuratedBody(req);if(!body)return send(400,{error:'invalid_offer'});
    if(body.action==='review')return send(410,{error:'public_listing_retired'});
    const result=await db.catalogOffers?.(verified.subject,verified.sessionId,body);
    if(!result||result.status==='unavailable')return send(503,{error:'offers_unavailable'});
    if(result.status==='denied')return send(403,{error:'offer_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_offer'});
    if(result.status==='conflict')return send(409,{error:'offer_conflict'});
    return send(200,result);
  }
  if(savedAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readCuratedBody(req);if(!body)return send(400,{error:'invalid_saved_product'});
    if(['submitPublicListing','autoIntakeGrant'].includes(String(body.action)))return send(410,{error:'public_listing_retired'});
    if(['pushClaim','pushFinish','pushOwnerFinish'].includes(String(body.action)))return send(400,{error:'invalid_saved_product'});
    const result=await db.savedProducts?.(verified.subject,verified.sessionId,body);
    if(!result||result.status==='unavailable')return send(503,{error:'saved_products_unavailable'});
    if(result.status==='denied')return send(403,{error:'saved_product_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_saved_product'});
    if(result.status==='conflict'||result.status==='limit')return send(409,{error:result.status==='limit'?'saved_product_limit':'saved_product_conflict'});
    if(result.status!=='ready')return send(503,{error:'saved_products_unavailable'});
    send(200,result);
    return;
  }
  if(curatedAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readCuratedBody(req);if(!body)return send(400,{error:'invalid_catalog'});
    const result=await db.curatedProducts?.(verified.subject,verified.sessionId,body);
    if(!result||result.status==='unavailable')return send(503,{error:'catalog_unavailable'});
    if(result.status==='denied')return send(403,{error:'catalog_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_catalog'});
    if(result.status==='conflict')return send(409,{error:'catalog_conflict'});
    return send(200,result);
  }
  if(productMatchAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readGarageBody(req);
    if(!body||!body.details||typeof body.details!=='object'||Array.isArray(body.details))return send(400,{error:'invalid_match'});
    const result=await db.productMatches?.(verified.subject,verified.sessionId,body.vehicleId,body.details);
    if(!result||result.status==='unavailable')return send(503,{error:'match_unavailable'});
    if(result.status==='denied')return send(403,{error:'match_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_match'});
    return send(200,result);
  }
  if(maintenanceAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readGarageBody(req);
    if(!body||!body.details||typeof body.details!=='object'||Array.isArray(body.details))return send(400,{error:'invalid_maintenance'});
    if(!(path==='/api/maintenance/list'?['list']:['record','setPlan']).includes(String((body.details as Record<string,unknown>).action)))return send(400,{error:'invalid_maintenance'});
    const result=await db.personalMaintenance?.(verified.subject,verified.sessionId,body.vehicleId,body.details);
    if(!result||result.status==='unavailable')return send(503,{error:'maintenance_unavailable'});
    if(result.status==='denied')return send(403,{error:'maintenance_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_maintenance'});
    return send(200,result);
  }
  if(analyticsAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readGarageBody(req);
    if(!body||!body.details||typeof body.details!=='object'||Array.isArray(body.details)||(body.details as Record<string,unknown>).action!=='list')return send(400,{error:'invalid_analytics'});
    const result=await db.personalAnalytics?.(verified.subject,verified.sessionId,body.vehicleId,body.details);
    if(!result||result.status==='unavailable')return send(503,{error:'analytics_unavailable'});
    if(result.status==='denied')return send(403,{error:'analytics_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_analytics'});
    return send(200,result);
  }
  if(expenseAction){
    const fail=(status:number,error:string,stage:string)=>{console.warn('A04 expense request rejected',{action:path==='/api/expenses/list'?'list':'record',status,stage});return send(status,{error});};
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return fail(503,'identity_unavailable','identity');
    if(verified.kind!=='verified')return fail(401,'identity_required','identity');
    const body=await readGarageBody(req);
    if(!body||!body.details||typeof body.details!=='object'||Array.isArray(body.details))return fail(400,'invalid_expense','input');
    const action=(body.details as Record<string,unknown>).action;
    if(action!==(path==='/api/expenses/list'?'list':'record'))return fail(400,'invalid_expense','input');
    const result=await db.personalExpenses?.(verified.subject,verified.sessionId,body.vehicleId,body.details);
    if(!result||result.status==='unavailable')return fail(503,'expenses_unavailable','database');
    if(result.status==='denied')return fail(403,'expense_denied','scope');
    if(result.status==='invalid')return fail(400,'invalid_expense','input');
    return send(200,result);
  }
  if(evidenceAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const handler=path==='/api/evidence/capture'?capture:evidence;
    if(!handler)return send(503,{error:'evidence_unavailable'});
    const body=await readGarageBody(req,710000);
    if(!body)return send(400,{error:'invalid_evidence'});
    const result=await handler(verified.subject,verified.sessionId,body.vehicleId,body.details,req.headers.authorization??'');
    return send(result.status==='ready'?200:result.status==='denied'?403:result.status==='invalid'?400:result.status==='conflict'?409:result.status==='limit'?429:503,result);
  }
  if(usageAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readGarageBody(req);
    if(!body||!body.details||typeof body.details!=='object'||Array.isArray(body.details))return send(400,{error:'invalid_usage'});
    const action=(body.details as Record<string,unknown>).action;
    if(path==='/api/usage/list'?action!=='list':(typeof action!=='string'||!['odometer','correction','reset','estimate','fuel','charging'].includes(action)))return send(400,{error:'invalid_usage'});
    const result=await db.personalUsage?.(verified.subject,verified.sessionId,body.vehicleId,body.details);
    if(!result||result.status==='unavailable')return send(503,{error:'usage_unavailable'});
    if(result.status==='denied')return send(403,{error:'usage_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_usage'});
    return send(200,result);
  }
  if(identifierAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=await readGarageBody(req);
    if(!body||(identifierAction==='read'&&body.details!==null))return send(400,{error:'invalid_vehicle'});
    const result=await db.vehicleIdentifiers?.(verified.subject,verified.sessionId,body.vehicleId,identifierAction,body.details);
    if(!result||result.status==='unavailable')return send(503,{error:'identifiers_unavailable'});
    if(result.status==='denied')return send(403,{error:'garage_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_identifier'});
    return send(200,result);
  }
  if(garageAction){
    const verified=await identity?.verify(req.headers.authorization);
    if(!verified||verified.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(verified.kind!=='verified')return send(401,{error:'identity_required'});
    const body=garageAction==='list'?null:await readGarageBody(req);
    if(garageAction!=='list'&&!body)return send(400,{error:'invalid_vehicle'});
    if(body&&garageAction!=='create'&&garageAction!=='edit'&&body.details!==null)return send(400,{error:'invalid_vehicle'});
    const result=await db.personalGarage?.(verified.subject,verified.sessionId,garageAction,body?.vehicleId??null,body?.details??null);
    if(!result||result.status==='unavailable')return send(503,{error:'garage_unavailable'});
    if(result.status==='denied')return send(403,{error:'garage_denied'});
    if(result.status==='invalid')return send(400,{error:'invalid_vehicle'});
    return send(200,result);
  }
  if(identityMutation){
    const result=await identity?.verify(req.headers.authorization);
    if(!result||result.kind==='unavailable')return send(503,{error:'identity_unavailable'});
    if(result.kind!=='verified')return send(401,{error:'identity_required'});
    if(path==='/api/identity/session'){
      const account=await db.establishIdentity?.(result.subject,result.sessionId);
      if(!account||account.status==='unavailable')return send(503,{error:'identity_unavailable'});
      if(account.status!=='active')return send(401,{error:'identity_required'});
      return send(200,{status:'active',accountId:account.accountId,locale:account.locale,timezone:account.timezone,providers:result.providers});
    }
    const kind=path==='/api/identity/requests/export'?'export':'delete';
    const request=await db.requestAccountControl?.(result.subject,result.sessionId,kind);
    if(!request||request.status==='unavailable')return send(503,{error:'identity_unavailable'});
    if(request.status!=='queued')return send(401,{error:'identity_required'});
    return send(202,{status:'queued',requestId:request.requestId});
  }
  return send(404,{error:'not_found'});
 };
 // Hold the admission lease until the handler settles, even if its client
 // disconnects. Releasing on socket close alone would allow abandoned DB work
 // to accumulate. Provider/DB deadlines and body limits remain independent.
 const server=createServer({headersTimeout:15_000,requestTimeout:60_000,connectionsCheckingInterval:1000},(req,res)=>{
  const release=admission.enter(req,res);if(!release)return;
  void handle(req,res).catch(()=>{
   if(res.destroyed||res.writableEnded)return;
   if(res.headersSent){res.destroy();return;}
   res.shouldKeepAlive=false;
   res.removeHeader('Content-Length');res.removeHeader('Content-Disposition');res.removeHeader('Content-Encoding');
   res.writeHead(503,{'Connection':'close','Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'});
   res.end(JSON.stringify({status:'unavailable',error:'temporarily_unavailable'}));
  }).finally(release);
 });
 if(db.contact33){
   const contact=db.contact33;
   server.once('listening',()=>{const cancel=contact.watch();server.once('close',cancel)});
 }
 if(parked?.signal){
   const signals=parked.signal;
   server.once('listening',()=>{const cancel=signals.watch();server.once('close',cancel)});
 }
 return server;
}
