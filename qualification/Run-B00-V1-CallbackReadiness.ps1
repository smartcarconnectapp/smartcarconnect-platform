# B00 local-only V1 callback readiness, no install, no network, no real coordinate access.
param([Parameter(Mandatory=$true)][string]$WorkRoot)
$ErrorActionPreference='Stop'
if($env:RUNNER_NAME -ne 'SmartCar'){throw 'Wrong runner'}
function Hash($p,$h){if(!(Test-Path -LiteralPath $p) -or (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ne $h){throw "Exact input/output mismatch: $p"}}
function Run($exe,[string[]]$argsList){& $exe @argsList;if($LASTEXITCODE -ne 0){throw "Native failure: $exe"}}
$ownerRoot=Join-Path $env:USERPROFILE 'Downloads\B00-Android-Synthetic-Pair'
$zip=Join-Path $ownerRoot 'original\B00-Android-Trial.zip'
$queue=Join-Path $ownerRoot 'src\PhoneQueue.java'
Hash $zip '63cf0189942d2d3d17a455e3a12b447039ab70e8a19146cc0447958ee9b420e5'
Hash $queue '6c0af0fadf9310c63ed33d352190967eb2561cd18dfe8155f15bc60d6d28131a'
Expand-Archive -LiteralPath $zip -DestinationPath $WorkRoot
$root=Join-Path $WorkRoot 'B00-Android-Trial'
$enc=[Text.UTF8Encoding]::new($false)
function Read($p){[IO.File]::ReadAllText($p)}
function Save($p,$s){[IO.File]::WriteAllText($p,$s.Replace("\r\n","`n").Replace("`r`n","`n"),$enc)}
function Replace-Once($s,$old,$new){if($s.Split([string[]]@($old),[StringSplitOptions]::None).Count -ne 2){throw 'Unexpected source anchor'};return $s.Replace($old,$new)}
$svc=Join-Path $root 'src\TrialService.java'
$act=Join-Path $root 'src\TrialActivity.java'
$man=Join-Path $root 'AndroidManifest.xml'
$build=Join-Path $root 'Build.ps1'
Hash $svc 'c29de9113b1c62ad8190063d5e03814b475eb2e53460c01b3f01f6857b5e6d4c'
Hash $act 'a31e39edc35d7b40f1a031ab7905e98c775c13babad4016b3a1cfc35f99fd918'
Hash $man 'c24ff29778a55dd6a692aec8a0c644219b5dd7d0a3fb22b8eb2ae47d00021f1f'
Hash $build '7f185f7e520f2472375acdf7b2019069edda117617b72848c580162eccec4b32'
Save "$root\src\PhoneQueue.java" (Replace-Once (Read $queue) '\\s*}\\s*' '\\s*\\}\\s*')
Hash "$root\src\PhoneQueue.java" 'dce714740efb60b18222a1503e3917cd5ce3cdffd9e41bba5e35de2b4afda9d2'
$bridge=@'
package app.smartcarconnect.b00trial;

import app.smartcarconnect.b00qualification.PhoneQueue;
import java.io.IOException;
import java.nio.file.Path;
import java.nio.file.Files;
import java.util.UUID;
import java.util.concurrent.*;

/** Local-only bridge. No Location object, coordinates, network or GPS scheduler access. */
final class CallbackQueue {
    private static CallbackQueue owner;
    private static volatile CallbackQueue latest;
    private final Path path;
    private final ThreadPoolExecutor worker = new ThreadPoolExecutor(1,1,0L,TimeUnit.MILLISECONDS,
            new ArrayBlockingQueue<Runnable>(20), r -> new Thread(r,"b00-callback-queue"));
    private final CountDownLatch closed = new CountDownLatch(1);
    private PhoneQueue queue; // worker-confined
    private volatile boolean accepting = true;
    private volatile String state = "INITIALIZING";
    private volatile int durableCount, pendingCount, gaps;
    private CallbackQueue(Path path) {this.path=path;}
    static synchronized CallbackQueue open(Path path, long endWall, long endMono, PhoneQueue.Clock clock) {
        if(owner != null) return null;
        CallbackQueue b = new CallbackQueue(path); owner=b; latest=b;
        b.worker.execute(() -> {
            try { b.queue = new PhoneQueue(path,UUID.randomUUID(),endWall,endMono,clock); b.state="READY"; }
            catch(IOException | RuntimeException e) { b.state="INIT_FAILED"; b.close(); }
        });
        return b;
    }
    synchronized boolean onAccepted() {
        if(!accepting) return false;
        try {
            worker.execute(() -> {
                if(!accepting || queue==null) return;
                try { queue.enqueueSyntheticFix(); durableCount++; pendingCount=queue.size(); }
                catch(IOException | RuntimeException e) { gaps++; state="QUEUE_FAILED"; close(); }
            });
            return true;
        } catch(RejectedExecutionException e) { gaps++; return false; }
    }
    synchronized void close() {
        if(!accepting) return;
        accepting=false;
        worker.getQueue().clear(); // discard not-yet-persisted markers; no replay
        worker.execute(() -> {
            boolean clean=false;
            try { if(queue!=null)queue.stop(); else Files.deleteIfExists(path); pendingCount=0; clean=true; state="PURGED"; }
            catch(IOException | RuntimeException e) { state="PURGE_FAILED"; }
            finally {
                queue=null;
                // Fail closed on cleanup failure until process restart.
                if(clean) release(this);
                closed.countDown();
            }
        });
        worker.shutdown();
    }
    private static synchronized void release(CallbackQueue b){if(owner==b)owner=null;}
    static String latestSummary(){CallbackQueue b=latest;return b==null?"NOT_STARTED":b.summary();}
    String summary(){return state+" | synthetic durable="+durableCount+" | pending="+pendingCount+" | gaps="+gaps;}
    boolean awaitClosed(long millis)throws InterruptedException{return closed.await(millis,TimeUnit.MILLISECONDS);}
}
'@
$test=@'
package app.smartcarconnect.b00trial;
import app.smartcarconnect.b00qualification.PhoneQueue;
import java.nio.file.*;
import java.io.*;
import java.util.concurrent.*;
import java.util.function.BooleanSupplier;
public final class CallbackQueueTest {
 static int n;
 static void check(boolean b,String name){if(!b)throw new AssertionError(name);System.out.println("PASS "+name);n++;}
 static class Clock implements PhoneQueue.Clock {
   volatile long w=1760000000000L,m=1000; public long utcMillis(){return w;} public long elapsedMillis(){return m;}
 }
 static void until(BooleanSupplier cond)throws Exception{long end=System.nanoTime()+TimeUnit.SECONDS.toNanos(5);while(!cond.getAsBoolean()&&System.nanoTime()<end)Thread.sleep(5);if(!cond.getAsBoolean())throw new AssertionError("deadline");}
 static int count(Path p)throws Exception{try(DataInputStream d=new DataInputStream(Files.newInputStream(p))){d.readUTF();d.readLong();d.readLong();return d.readInt();}}
 public static void main(String[] args)throws Exception{
  Path dir=Files.createTempDirectory("b00-callback-local-");Path f=dir.resolve("queue.bin");Clock c=new Clock();CallbackQueue b=null;
  try {
   b=CallbackQueue.open(f,c.w+5400000,c.m+5400000,c);final CallbackQueue first=b;
   until(()->first.summary().startsWith("READY"));check(count(f)==0,"no event before accepted callback");
   check(CallbackQueue.open(f,c.w+10000,c.m+10000,c)==null,"exclusive session queue owner");
   check(b.onAccepted(),"accepted callback queued");until(()->first.summary().contains("durable=1 | pending=1"));check(count(f)==1,"durable synthetic marker from accepted callback");
   check(b.onAccepted(),"second callback queued");until(()->first.summary().contains("durable=2 | pending=2"));check(count(f)==2,"two distinct durable markers");
   b.close();check(!b.onAccepted(),"stop immediately closes callback admission");check(b.awaitClosed(5000)&&!Files.exists(f)&&b.summary().startsWith("PURGED"),"stop purges queue");
   Files.write(f,new byte[]{1,2,3});b=CallbackQueue.open(f,c.w+1000,c.m+1000,c);final CallbackQueue second=b;
   until(()->second.summary().startsWith("READY"));check(count(f)==0,"new explicit session discards abandoned marker file");
   c.m+=1000;c.w+=1000;b.onAccepted();check(b.awaitClosed(5000)&&!Files.exists(f),"expiry rejects callback and purges");
   b=CallbackQueue.open(f,c.w+10000,c.m+10000,c);final CallbackQueue third=b;until(()->third.summary().startsWith("READY"));c.w--;b.onAccepted();check(b.awaitClosed(5000)&&!Files.exists(f),"clock rollback fails closed");
   System.out.println("TOTAL "+n+" PASS");
  }finally{if(b!=null){b.close();b.awaitClosed(5000);}Files.deleteIfExists(f);Files.deleteIfExists(dir);}
 }
}
'@
Save "$root\src\CallbackQueue.java" ($bridge.TrimEnd([char]10,[char]13)+"`n")
Save "$root\src\CallbackQueueTest.java" ($test.TrimEnd([char]10,[char]13)+"`n")
Hash "$root\src\CallbackQueue.java" 'f2fd8a452b0a2d0f080e553c48556993c4143c4c660ebf15d9a612ab48cd35e3'
Hash "$root\src\CallbackQueueTest.java" 'a7e491daaf8175d1d1b849866beb2cb31ed02c5838cbed6e1ceb605c7e3f6a5c'
$s=Read $svc
$s=Replace-Once $s '    private LocationManager lm;' ("    private CallbackQueue callbackQueue;`n    private LocationManager lm;")
$insert=@'
        long remaining=Math.max(0,begin+LIMIT-SystemClock.elapsedRealtime());
        callbackQueue=CallbackQueue.open(new java.io.File(getCacheDir(),"b00-callback-queue.bin").toPath(),System.currentTimeMillis()+remaining,begin+LIMIT,
                new app.smartcarconnect.b00qualification.PhoneQueue.Clock(){public long utcMillis(){return System.currentTimeMillis();}public long elapsedMillis(){return SystemClock.elapsedRealtime();}});
        save("RUNNING"); requestSlot(); return START_NOT_STICKY;
'@
$s=Replace-Once $s '        save("RUNNING"); requestSlot(); return START_NOT_STICKY;' $insert
$s=Replace-Once $s '        if(valid)fixes++;else missed++;' '        if(valid){fixes++;if(callbackQueue!=null)callbackQueue.onAccepted();}else missed++;'
$s=Replace-Once $s '        if(active){active=false;handler.removeCallbacksAndMessages(null);removeListener();save(state);}' '        if(active){active=false;handler.removeCallbacksAndMessages(null);removeListener();if(callbackQueue!=null)callbackQueue.close();save(state);}'
$s=Replace-Once $s 'if(active){active=false;handler.removeCallbacksAndMessages(null);removeListener();save("STOPPED");}' 'if(active){active=false;handler.removeCallbacksAndMessages(null);removeListener();if(callbackQueue!=null)callbackQueue.close();save("STOPPED");}'
Save $svc $s
$s=Read $act
$s=$s.Replace('SmartCarConnect B00 | GPS Trial','SmartCarConnect B00 | V1 Callback Queue (local)').Replace('Local test only. No internet. No coordinates saved.','Local test only. No internet. No coordinates saved. Accepted GPS fixes enqueue synthetic markers only.').Replace('report.setText(status);','report.setText(status+"\nCallback queue: "+CallbackQueue.latestSummary());')
Save $act $s
$s=(Read $man).Replace('package="app.smartcarconnect.b00trial"','package="app.smartcarconnect.b00callback"').Replace('android:label="SCC GPS Trial"','android:label="SCC V1 Callback Queue"').Replace('android:name=".TrialActivity"','android:name="app.smartcarconnect.b00trial.TrialActivity"').Replace('android:name=".TrialService"','android:name="app.smartcarconnect.b00trial.TrialService"')
Save $man $s
$s=(Read $build).Replace('"$root\src\TrialService.java")','"$root\src\TrialService.java","$root\src\PhoneQueue.java","$root\src\CallbackQueue.java")').Replace('SCC-GPS-Trial.apk','SCC-V1-Callback-Queue.apk')
Save $build $s
Hash $svc '25ba61dadc44b78d34f78e8df4508aa3da37b713e02844928ffae0d432cb34ed'
Hash $act 'd5090f1ab20455e32515bb4910545198ceceaa80310e564c867f659c06bda13b'
Hash $man '38a660aaf9da53a52e5d1429e073c3cff219cc9073389f99dd673d42f999a445'
Hash $build 'e16e7adf37947c994a4328dee25f16eb40ad6c64e3db83049a6547e0c9c59577'
$jdk="$env:ProgramFiles\Android\Android Studio\jbr"
$classes=Join-Path $WorkRoot 'test-classes'
New-Item -ItemType Directory -Path $classes | Out-Null
Run "$jdk\bin\javac.exe" @('--release','8','-encoding','UTF-8','-d',$classes,"$root\src\PhoneQueue.java","$root\src\CallbackQueue.java","$root\src\CallbackQueueTest.java")
Run "$jdk\bin\java.exe" @('-cp',$classes,'app.smartcarconnect.b00trial.CallbackQueueTest')
& $build
$apks=@(Get-ChildItem -LiteralPath $root -Directory -Filter 'build-*' | ForEach-Object {Join-Path $_.FullName 'SCC-V1-Callback-Queue.apk'} | Where-Object {Test-Path -LiteralPath $_})
if($apks.Count -ne 1){throw 'Exact readiness APK not found'}
Write-Host 'B00 LOCAL-ONLY CALLBACK READINESS APK BUILT; NO INSTALL OR GPS START'
