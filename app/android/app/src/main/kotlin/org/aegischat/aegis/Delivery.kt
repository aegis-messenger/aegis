package org.aegischat.aegis

import android.Manifest
import android.app.*
import android.content.*
import android.content.pm.PackageManager
import android.os.Build
import android.os.IBinder
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

class AegisApplication : Application() {
    val runtime by lazy { DeliveryRuntime(this) }
}

class DeliveryRuntime(private val app: AegisApplication) {
    val engine = FlutterEngine(app)
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "org.aegischat.aegis/delivery")
    private val prefs = app.getSharedPreferences("delivery-v1", Context.MODE_PRIVATE)
    private val manager = app.getSystemService(NotificationManager::class.java)
    var activity: MainActivity? = null
    var visible = false
    private var permissionResult: MethodChannel.Result? = null
    private var enabling: Map<*, *>? = null
    private val destination get() = prefs.getString("destination",null)
    val enabled: Boolean get() = prefs.getBoolean("enabled", false)
    private fun permitted(): Boolean =
        (Build.VERSION.SDK_INT < 33 || app.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
        manager.areNotificationsEnabled() && (Build.VERSION.SDK_INT < 26 || manager.getNotificationChannel("messages")?.importance != NotificationManager.IMPORTANCE_NONE)

    init {
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel("calls",app.getString(R.string.calls_channel),NotificationManager.IMPORTANCE_HIGH))
            manager.createNotificationChannel(NotificationChannel("delivery", app.getString(R.string.delivery_channel), NotificationManager.IMPORTANCE_LOW))
            manager.createNotificationChannel(NotificationChannel("messages", app.getString(R.string.messages_channel), NotificationManager.IMPORTANCE_HIGH))
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "state" -> result.success(mapOf("enabled" to enabled, "visible" to visible, "permitted" to permitted(),
                    "account" to prefs.getString("account",""), "height" to prefs.getInt("height",0), "tip" to prefs.getString("tip","")))
                "enable" -> {
                    val screen = activity
                    if (screen == null || !visible || permissionResult != null) {result.success(false); return@setMethodCallHandler}
                    enabling = call.arguments as? Map<*, *>
                    permissionResult = result
                    if (Build.VERSION.SDK_INT >= 33 && app.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
                        screen.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7401)
                    else finishPermission()
                }
                "disable" -> {
                    prefs.edit().putBoolean("enabled",false).commit()
                    app.stopService(Intent(app, DeliveryService::class.java))
                    manager.cancelAll()
                    result.success(null)
                    changed()
                }
                "settings" -> {
                    val intent = if(Build.VERSION.SDK_INT>=26) Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(android.provider.Settings.EXTRA_APP_PACKAGE,app.packageName)
                        else Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,android.net.Uri.parse("package:"+app.packageName))
                    activity?.startActivity(intent)
                    result.success(null)
                }
                "callCapture" -> {
                    val video = call.arguments as? Boolean
                    val intent = Intent(app,CallCaptureService::class.java)
                    try {
                        if(video == null) app.stopService(intent)
                        else {
                            intent.putExtra("video",video)
                            if(Build.VERSION.SDK_INT >= 26) app.startForegroundService(intent) else app.startService(intent)
                        }
                        result.success(null)
                    } catch(e:RuntimeException){ result.error("call_service",e.message,null) }
                }
                "callNotification" -> {
                    val chat = call.arguments as? String
                    if (chat == null) manager.cancel(3)
                    else if (!visible && enabled && permitted()) {
                        val builder = builder("calls").setSmallIcon(R.drawable.ic_delivery)
                            .setContentTitle("Aegis").setContentText(app.getString(R.string.incoming_call))
                            .setCategory(Notification.CATEGORY_CALL).setVisibility(Notification.VISIBILITY_SECRET)
                            .setContentIntent(launch(chat)).setAutoCancel(true)
                        if (Build.VERSION.SDK_INT >= 26) builder.setTimeoutAfter(55000)
                        manager.notify(3,builder.build())
                    }
                    result.success(null)
                }
                "destination" -> result.success(destination)
                "opened" -> {
                    if(destination==call.arguments) prefs.edit().remove("destination").apply()
                    result.success(null)
                }
                "checkpoint" -> {
                    val account=call.argument<String>("account")
                    if(enabled && account==prefs.getString("account","") && permitted()){
                        val seen = (prefs.getString("seen","")?:"").split(',').filter{it.isNotEmpty()}.toMutableList()
                        for(row in call.argument<List<Map<String,String>>>("messages").orEmpty()){
                            val key=row["key"] ?: continue
                            val chat=row["chat"] ?: continue
                            if(!seen.contains(key)){
                                if(!visible) notifyChat(chat)
                                seen.add(key)
                            }
                        }
                        prefs.edit().putInt("height",call.argument<Int>("height")?:0).putString("tip",call.argument<String>("tip"))
                            .putString("seen",seen.takeLast(256).joinToString(",")).commit()
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    }
    fun finishPermission(){
        val reply=permissionResult ?: return
        val args=enabling
        enabling=null;permissionResult=null
        if(!permitted() || activity==null || args?.get("account") !is String){reply.success(false);return}
        try{
            prefs.edit().putBoolean("enabled",true).putString("account",args["account"] as String)
                .putInt("height", args["height"] as? Int ?: 0).putString("tip",args["tip"] as? String ?: "").putString("seen","").commit()
            startDelivery(app)
            reply.success(true)
        }catch(e:RuntimeException){
            prefs.edit().putBoolean("enabled",false).commit()
            reply.error("service",e.localizedMessage,null)
        }
        changed()
    }
    fun detach(screen: MainActivity) {
        if(activity===screen) {activity=null; visible=false; permissionResult?.success(false); permissionResult=null; enabling=null; changed()}
    }
    fun changed(){ channel.invokeMethod("changed",null) }
    fun open(chat:String?){
        if(chat!=null && chat.matches(Regex("[a-f0-9]{64}"))){prefs.edit().putString("destination",chat).commit(); manager.cancel(chat,2); channel.invokeMethod("navigate",null)}
    }
    private fun launch(chat:String?):PendingIntent{
        val intent=Intent(app,MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if(chat!=null){intent.action=app.packageName+".OPEN."+chat; intent.putExtra("conversation",chat)}
        return PendingIntent.getActivity(app,0,intent,PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }
    @Suppress("DEPRECATION")
    private fun builder(id:String)= if(Build.VERSION.SDK_INT>=26) Notification.Builder(app,id) else Notification.Builder(app)
    fun callOngoing():Notification=builder("delivery").setSmallIcon(R.drawable.ic_delivery).setContentTitle("Aegis")
        .setContentText(app.getString(R.string.call_active)).setCategory(Notification.CATEGORY_CALL)
        .setOngoing(true).setContentIntent(launch(null)).build()
    fun ongoing():Notification=builder("delivery").setGroup("aegis.connection").setSmallIcon(R.drawable.ic_delivery).setContentTitle("Aegis")
        .setContentText(app.getString(R.string.delivery_active)).setOngoing(true).setShowWhen(false).setContentIntent(launch(null)).build()
    private fun notifyChat(chat:String){
        val note=builder("messages").setGroup("aegis.messages").setSmallIcon(R.drawable.ic_delivery).setContentTitle("Aegis")
            .setContentText(app.getString(R.string.message_arrived)).setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_SECRET).setContentIntent(launch(chat)).setAutoCancel(true).build()
        manager.notify(chat,2,note)
    }
}

fun startDelivery(context:Context){
    val intent=Intent(context,DeliveryService::class.java)
    if(Build.VERSION.SDK_INT>=26) context.startForegroundService(intent) else context.startService(intent)
}

class DeliveryService:Service(){
    override fun onBind(intent:Intent?):IBinder?=null
    override fun onStartCommand(intent:Intent?, flags:Int,startId:Int):Int{
        val runtime=(application as AegisApplication).runtime
        startForeground(1,runtime.ongoing())
        if(!runtime.enabled){stopSelf();return START_NOT_STICKY}
        runtime.changed()
        return START_STICKY
    }
}
class DeliveryBoot:BroadcastReceiver(){
    override fun onReceive(context:Context,intent:Intent){
        if(intent.action in setOf(Intent.ACTION_BOOT_COMPLETED,Intent.ACTION_MY_PACKAGE_REPLACED) &&
            context.getSharedPreferences("delivery-v1",Context.MODE_PRIVATE).getBoolean("enabled",false)){
            try{startDelivery(context)}catch(_:IllegalStateException){/* Resume on next user launch. */}
        }
    }
}


class CallCaptureService:Service() {
    override fun onBind(intent:Intent?):IBinder?=null
    override fun onStartCommand(intent:Intent?,flags:Int,startId:Int):Int {
        val note=(application as AegisApplication).runtime.callOngoing()
        if(Build.VERSION.SDK_INT >= 30) {
            val type=android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                (if(intent?.getBooleanExtra("video",false)==true) android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA else 0)
            startForeground(4,note,type)
        } else startForeground(4,note)
        return START_NOT_STICKY
    }
}
