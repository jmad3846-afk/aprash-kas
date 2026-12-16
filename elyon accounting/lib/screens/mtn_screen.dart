import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/database/app_database.dart';
import '../providers/database_provider.dart';
import '../services/pdf_service.dart';

num? _mtnNum(Object? value) => value is num
    ? value
    : (value == null ? null : num.tryParse(value.toString().trim().replaceAll(',', '')));
int? _mtnInt(Object? value) => _mtnNum(value)?.toInt();
double _mtnTaskRate(Map<String, Object?> job) =>
    _mtnNum(job['live_location_rate'] ?? job['location_rate'])?.toDouble() ?? 0;
double _mtnSelectedTasksTotal(
  List<Map<String, Object?>> jobs,
  Set<int> selected,
) =>
    jobs
        .where((job) => selected.contains(_mtnInt(job['id']) ?? -1))
        .fold<double>(0, (sum, job) => sum + _mtnTaskRate(job));

class MtnScreen extends ConsumerStatefulWidget {
  const MtnScreen({super.key});
  @override
  ConsumerState<MtnScreen> createState() => _MtnScreenState();
}

class _MtnScreenState extends ConsumerState<MtnScreen> with SingleTickerProviderStateMixin {
  late final TabController tabs = TabController(length: 5, vsync: this)..addListener(() => setState((){}));
  final search = TextEditingController();
  @override
  void dispose() { tabs.dispose(); search.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final db=ref.watch(databaseProvider);
    return Column(children:[TabBar(controller:tabs,isScrollable:true,tabs:const[Tab(text:'السيارات'),Tab(text:'السائقون'),Tab(text:'إيرادات MTN'),Tab(text:'مصروفات MTN'),Tab(text:'إحصائيات')]), Expanded(child:TabBarView(controller:tabs,children:[_vehicles(db),_drivers(db),_categories(db,true),_categories(db,false),_statistics(db)]))]);
  }
  Widget _searchBox()=>Padding(padding:const EdgeInsets.all(10),child:TextField(controller:search,decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'بحث',border:OutlineInputBorder(),isDense:true),onChanged:(_)=>setState((){})));
  Widget _vehicles(db)=>FutureBuilder<List<Map<String,Object?>>>(future:db.rows("SELECT * FROM mtn_vehicles WHERE channel='mtn_regular' ORDER BY name"),builder:(c,s){if(!s.hasData)return const Center(child:CircularProgressIndicator());final rows=s.data!.where((x)=>x.values.any((v)=>'$v'.toLowerCase().contains(search.text.toLowerCase()))).toList();return Column(children:[_searchBox(),Expanded(child:ListView(children:rows.map((v)=>Card(child:ListTile(title:Text('${v['name']}'),subtitle:Text('${v['plate']??''} • ${v['color']??''} • ${v['model']??''}'),trailing:Wrap(spacing:2,runSpacing:2,children:[TextButton.icon(onPressed:()=>_vehicleHistory(v),icon:const Icon(Icons.receipt_long_outlined),label:const Text('السجل')),TextButton.icon(onPressed:()=>_vehicle(v),icon:const Icon(Icons.edit_outlined),label:const Text('تعديل')),TextButton.icon(onPressed:()=>_refuels(v),icon:const Icon(Icons.local_gas_station_outlined),label:const Text('حركات التعبئة')),TextButton.icon(onPressed:()=>_stockRevenue(v),icon:const Icon(Icons.inventory_2_outlined),label:const Text('إيراد مخزون')),TextButton.icon(onPressed:()=>_vehiclePdf(v),icon:const Icon(Icons.picture_as_pdf_outlined),label:const Text('PDF'))])))).toList())),_addButton('إضافة سيارة',()=>_vehicle(null))]);});
  Future<void> _vehicleHistory(Map<String,Object?> vehicle) async {
    final db=ref.read(databaseProvider);
    final id=_mtnInt(vehicle['id']);
    if(id==null)return;
    final rows=await db.rows("SELECT source_type,movement_type,amount,currency,quantity,driver_name,occurred_at,notes FROM mtn_balance_movements WHERE channel='mtn_regular' AND vehicle_id=? ORDER BY occurred_at DESC,id DESC",[Variable(id)]);
    final jobs=await db.rows('SELECT j.*,d.name driver_name FROM mtn_driver_jobs j LEFT JOIN mtn_drivers d ON d.id=j.driver_id WHERE j.vehicle_id=? ORDER BY j.job_date DESC,j.id DESC',[Variable(id)]);
    if(!mounted)return;
    await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:Text('سجل السيارة ${vehicle['name']}'),content:SizedBox(width:620,height:520,child:ListView(children:[const Text('الفواتير والحركات المالية'),if(rows.isEmpty)const ListTile(title:Text('لا توجد حركات')),for(final row in rows)ListTile(title:Text('${row['movement_type']} • ${_mtnNum(row['amount']) ?? 0} ${row['currency']}'),subtitle:Text('${row['occurred_at'] ?? ''} • من قام بالعملية: ${row['driver_name'] ?? 'غير محدد'}${row['notes']==null?'':' • ${row['notes']}'}')),const Divider(),const Text('المهمات'),if(jobs.isEmpty)const ListTile(title:Text('لا توجد مهمات')),for(final job in jobs)ListTile(title:Text('${job['job_date']} • كمية ${_mtnNum(job['task_qty']) ?? 0}'),subtitle:Text('من قام بالعملية: ${job['driver_name'] ?? 'غير محدد'} • الدبو ${_mtnNum(job['actual_dabol_qty']) ?? 0}'))])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إغلاق'))]));
  }
  Future<void> _vehicle(Map<String,Object?>? v) async {
    final cs=[for(final k in ['name','plate','color','model','notes'])TextEditingController(text:'${v?[k]??''}')];
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(v==null?'إضافة سيارة':'تعديل سيارة'),content:Column(mainAxisSize:MainAxisSize.min,children:[for(var i=0;i<cs.length;i++)_field(cs[i],['اسم السيارة','رقم اللوحة','اللون','النوع / الموديل','ملاحظات'][i])]),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))]));
    final db=ref.read(databaseProvider);
    if(ok==true&&cs[0].text.trim().isNotEmpty){
      final expenseName='مصاريف سيارة - ${cs[0].text.trim()}${cs[1].text.trim().isEmpty?'':' (${cs[1].text.trim()})'}';
      await db.transaction(()async{
        if(v==null){
          await db.exec("INSERT INTO mtn_vehicles(name,plate,color,model,notes,channel) VALUES(?,?,?,?,?,'mtn_regular')",cs.map((x)=>Variable(x.text.trim())).toList());
          await db.exec('INSERT OR IGNORE INTO mtn_expense_categories(name) VALUES(?)',[Variable(expenseName)]);
          await db.exec('INSERT OR IGNORE INTO expense_categories(name) VALUES(?)',[Variable(expenseName)]);
        }else{
          await db.exec("UPDATE mtn_vehicles SET name=?,plate=?,color=?,model=?,notes=?,channel='mtn_regular' WHERE id=?",[...cs.map((x)=>Variable(x.text.trim())),Variable(v['id'])]);
          final oldPlate='${v['plate']??''}'.trim();
          final oldName='مصاريف سيارة - ${v['name']}${oldPlate.isEmpty?'':' ($oldPlate)'}';
          await db.exec('INSERT OR IGNORE INTO mtn_expense_categories(name) VALUES(?)',[Variable(expenseName)]);
          await db.exec('INSERT OR IGNORE INTO expense_categories(name) VALUES(?)',[Variable(expenseName)]);
          final old=await db.rows('SELECT id FROM mtn_expense_categories WHERE name=?',[Variable(oldName)]);
          final newId=await db.rows('SELECT id FROM mtn_expense_categories WHERE name=?',[Variable(expenseName)]);
          if(old.isNotEmpty&&newId.isNotEmpty&&old.first['id']!=newId.first['id']){
            await db.exec('UPDATE mtn_expenses SET category_id=? WHERE category_id=?',[Variable(newId.first['id']),Variable(old.first['id'])]);
          }
          final globalOld=await db.rows('SELECT id FROM expense_categories WHERE name=?',[Variable(oldName)]);
          final globalNew=await db.rows('SELECT id FROM expense_categories WHERE name=?',[Variable(expenseName)]);
          if(globalOld.isNotEmpty&&globalNew.isNotEmpty&&globalOld.first['id']!=globalNew.first['id'])await db.exec('UPDATE expenses SET category_id=? WHERE category_id=?',[Variable(globalNew.first['id']),Variable(globalOld.first['id'])]);
        }
      });
      if(mounted)setState((){});
    }
    for(final x in cs)x.dispose();
  }
  Future<void> _refuels(Map<String,Object?> vehicle) async {
    final db=ref.read(databaseProvider);
    final qty=TextEditingController();
    final date=TextEditingController(text:DateTime.now().toIso8601String().substring(0,10));
    final memo=TextEditingController();
    final jobs=await db.rows('SELECT id,job_date,task_qty FROM mtn_driver_jobs WHERE vehicle_id=? ORDER BY job_date DESC,id DESC',[Variable(vehicle['id'])]);
    Future<List<Map<String,Object?>>> load()=>db.rows('SELECT r.*,j.job_date FROM mtn_vehicle_refuels r LEFT JOIN mtn_driver_jobs j ON j.id=r.job_id WHERE r.vehicle_id=? ORDER BY r.refuel_date DESC,r.id DESC',[Variable(vehicle['id'])]);
    await showDialog<void>(context:context,builder:(c)=>StatefulBuilder(builder:(c,refresh){
      var jobId=-1;
      return AlertDialog(title:Text('حركات التعبئة • ${vehicle['name']}'),content:SizedBox(width:560,height:500,child:Column(children:[
        Expanded(child:FutureBuilder<List<Map<String,Object?>>>(future:load(),builder:(c,s)=>!s.hasData?const Center(child:CircularProgressIndicator()):s.data!.isEmpty?const Center(child:Text('لا توجد حركات تعبئة')):ListView(children:s.data!.map((x)=>ListTile(leading:const Icon(Icons.local_gas_station_outlined),title:Text('${x['quantity']}'),subtitle:Text('${x['refuel_date']} • ${x['job_date']==null?'غير مرتبطة بمهمة':'مهمة ${x['job_date']}'} • ${x['memo']??''}'))).toList()))),
        Align(alignment:Alignment.centerLeft,child:FilledButton.icon(onPressed:()async{
          final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(builder:(d,refreshForm)=>AlertDialog(title:const Text('إضافة حركة تعبئة'),content:Column(mainAxisSize:MainAxisSize.min,children:[
            if(jobs.isNotEmpty)DropdownButtonFormField<int>(value:jobId,decoration:const InputDecoration(labelText:'ربط بمهمة (اختياري)'),items:[const DropdownMenuItem(value:-1,child:Text('بدون ربط')), ...jobs.map((j)=>DropdownMenuItem(value:j['id'] as int,child:Text('${j['job_date']} • كمية ${j['task_qty']}')))],onChanged:(v)=>refreshForm(()=>jobId=v??-1)) else const Align(alignment:Alignment.centerRight,child:Text('لا توجد مهمات لهذه السيارة')),
            _field(qty,'الكمية المعبأة',numeric:true),_field(date,'التاريخ'),_field(memo,'ملاحظات'),
            const Text('حركة معلوماتية للسيارة فقط؛ لا تغيّر المخزون.',style:TextStyle(color:Colors.blueGrey)),
          ]),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('حفظ'))])));
          final amount=double.tryParse(qty.text)??0;
          if(ok==true&&amount>0){await db.exec('INSERT INTO mtn_vehicle_refuels(vehicle_id,quantity,refuel_date,memo,job_id) VALUES(?,?,?,?,?)',[Variable(vehicle['id']),Variable(amount),Variable(date.text),Variable(memo.text),Variable(jobId<0?null:jobId)]);qty.clear();memo.clear();refresh((){});}
        },icon:const Icon(Icons.add),label:const Text('إضافة حركة تعبئة'))),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إغلاق'))]);
    }));
    qty.dispose();date.dispose();memo.dispose();
  }
  Widget _drivers(db)=>FutureBuilder<List<Map<String,Object?>>>(future:db.rows('SELECT * FROM mtn_drivers ORDER BY name'),builder:(c,s){if(!s.hasData)return const Center(child:CircularProgressIndicator());final rows=s.data!.where((x)=>x.values.any((v)=>'$v'.toLowerCase().contains(search.text.toLowerCase()))).toList();return Column(children:[_searchBox(),Expanded(child:ListView(children:rows.map((d)=>Card(child:ListTile(title:Text('${d['name']}'),subtitle:Text('${d['phone']??''}'),onTap:()=>_details(d),trailing:Wrap(children:[IconButton(tooltip:'تعديل السائق',onPressed:()=>_driver(d),icon:const Icon(Icons.edit_outlined)),IconButton(tooltip:'إضافة سجل مهمة',onPressed:()=>_job(d),icon:const Icon(Icons.note_add)),IconButton(tooltip:'دفع أجور',onPressed:()=>_pay(d),icon:const Icon(Icons.payments))])))).toList())),Wrap(spacing:8,children:[_addButton('إضافة سائق',()=>_driver()),_addButton('إدارة المواقع والتسعيرة',_locations)])]);});

  Future<void> _locations() async {
    final db=ref.read(databaseProvider);
    final name=TextEditingController(),rate=TextEditingController();
    await showDialog<void>(context:context,builder:(c)=>StatefulBuilder(builder:(c,refresh)=>AlertDialog(title:const Text('المواقع وتسعيرتها'),content:SizedBox(width:440,child:Column(mainAxisSize:MainAxisSize.min,children:[_field(name,'اسم الموقع'),_field(rate,'تسعيرة الموقع للمهمة الواحدة',numeric:true),const SizedBox(height:8),SizedBox(height:240,child:FutureBuilder<List<Map<String,Object?>>>(future:db.rows('SELECT * FROM mtn_locations ORDER BY name'),builder:(c,s)=>!s.hasData?const Center(child:CircularProgressIndicator()):ListView(children:s.data!.map((row)=>ListTile(title:Text('${row['name']}'),subtitle:Text('سعر المهمة الواحدة: ${row['rate']}'),trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:()async{await db.exec('DELETE FROM mtn_locations WHERE id=?',[Variable(row['id'])]);refresh((){});}))).toList())))])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إغلاق')),FilledButton(onPressed:()async{final value=double.tryParse(rate.text.trim());if(name.text.trim().isEmpty||value==null||value<0)return;await db.exec('INSERT INTO mtn_locations(name,rate) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET rate=excluded.rate',[Variable(name.text.trim()),Variable(value)]);name.clear();rate.clear();refresh((){});},child:const Text('حفظ الموقع'))])));
    name.dispose();rate.dispose();
  }
  Future<void> _driver([Map<String,Object?>? driver]) async {final cs=[TextEditingController(text:'${driver?['name']??''}'),TextEditingController(text:'${driver?['phone']??''}')];final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(driver==null?'إضافة سائق':'تعديل السائق'),content:Column(mainAxisSize:MainAxisSize.min,children:[_field(cs[0],'اسم السائق'),_field(cs[1],'رقم الهاتف')]),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))]));if(ok==true&&cs[0].text.trim().isNotEmpty){if(driver==null)await ref.read(databaseProvider).exec('INSERT INTO mtn_drivers(name,phone) VALUES(?,?)',cs.map((x)=>Variable(x.text.trim())).toList());else await ref.read(databaseProvider).exec('UPDATE mtn_drivers SET name=?,phone=? WHERE id=?',[...cs.map((x)=>Variable(x.text.trim())),Variable(driver['id'])]);}for(final x in cs)x.dispose();if(mounted)setState((){});}
  Future<void> _job([Map<String,Object?>? preset, Map<String,Object?>? existing]) async {
    final db=ref.read(databaseProvider), drivers=await db.rows('SELECT id,name,phone FROM mtn_drivers ORDER BY name'), vehicles=await db.rows("SELECT id,name,plate FROM mtn_vehicles WHERE channel='mtn_regular' ORDER BY name");
    final locations=await db.rows('SELECT id,name,rate FROM mtn_locations ORDER BY name');
    final date=TextEditingController(text:'${existing?['job_date']??DateTime.now().toIso8601String().substring(0,10)}'), assistant=TextEditingController(text:'${existing?['assistant_name']??''}'), task=TextEditingController(text:'${existing?['task_qty']??''}'), dabo=TextEditingController(text:'${existing?['actual_dabol_qty']??''}');
    int? driverId=_mtnInt(existing?['driver_id']) ?? _mtnInt(preset?['id']), vehicleId=_mtnInt(existing?['vehicle_id']) ?? (vehicles.isEmpty?null:_mtnInt(vehicles.first['id']));
    int? locationId=_mtnInt(existing?['location_id']);
    final rate=TextEditingController(text:'${existing?['location_rate']??(locations.where((x)=>_mtnInt(x['id'])==locationId).firstOrNull?['rate']??0)}');
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,refresh)=>AlertDialog(title:Text(existing==null?'تسجيل مهمة':'تعديل سجل المهمة'),content:SizedBox(width:480,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      Autocomplete<Map<String,Object?>>(displayStringForOption:(x)=>'${x['name']} • ${x['phone']??''}',optionsBuilder:(value)=>drivers.where((x)=>'${x['name']} ${x['phone']??''}'.toLowerCase().contains(value.text.toLowerCase())),onSelected:(x)=>refresh(()=>driverId=_mtnInt(x['id'])!),fieldViewBuilder:(context,controller,focus,onSubmit){if(preset!=null&&controller.text.isEmpty)controller.text='${preset['name']}';if(existing!=null&&controller.text.isEmpty)controller.text='${drivers.where((x)=>_mtnInt(x['id'])==driverId).firstOrNull?['name']??''}';return TextField(controller:controller,focusNode:focus,decoration:const InputDecoration(labelText:'اختيار السائق',border:OutlineInputBorder()));}),
      _field(assistant,'اسم المعاون (اختياري)'),
      DropdownButtonFormField<int>(value:vehicleId,decoration:const InputDecoration(labelText:'السيارة'),items:vehicles.map((x)=>DropdownMenuItem(value:_mtnInt(x['id'])!,child:Text('${x['name']} • ${x['plate']??''}'))).toList(),onChanged:(x)=>refresh(()=>vehicleId=x)),
      DropdownButtonFormField<int?>(value:locationId,decoration:const InputDecoration(labelText:'الموقع (اختياري)'),items:[const DropdownMenuItem<int?>(value:null,child:Text('بدون موقع')), ...locations.map((x)=>DropdownMenuItem<int?>(value:_mtnInt(x['id'])!,child:Text('${x['name']} • تسعيرة ${x['rate']}')))],onChanged:(x)=>refresh(() {locationId=x;rate.text='${locations.where((row)=>_mtnInt(row['id'])==x).firstOrNull?['rate']??0}';})),
      _field(rate,'سعر المهمة الواحدة للموقع',numeric:true),
      _field(date,'التاريخ'),_field(task,'كمية المهمة',numeric:true),_field(dabo,'كمية الدبو الفعلية',numeric:true),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('إلغاء')),FilledButton(onPressed:driverId!=null&&vehicleId!=null?()=>Navigator.pop(c,true):null,child:const Text('حفظ المهمة'))])));
    if(ok==true){final args={ 'driver':driverId!, 'date':date.text,'taskQty':double.tryParse(task.text)??0,'actualQty':double.tryParse(dabo.text)??0,'assistant':assistant.text.trim(),'vehicle':vehicleId!,'locationId':locationId,'locationRate':double.tryParse(rate.text)??0};if(existing==null){await db.recordDriverJob(args['driver'] as int,args['date'] as String,args['taskQty'] as double,args['actualQty'] as double,assistant:args['assistant'] as String,vehicle:args['vehicle'] as int,locationId:locationId,locationRate:args['locationRate'] as double);}else{await db.updateDriverJob(id:_mtnInt(existing['id'])!,driver:args['driver'] as int,date:args['date'] as String,taskQty:args['taskQty'] as double,actualQty:args['actualQty'] as double,assistant:args['assistant'] as String,vehicle:args['vehicle'] as int,locationId:locationId,locationRate:args['locationRate'] as double);}}
    date.dispose();assistant.dispose();task.dispose();dabo.dispose();rate.dispose();if(mounted)setState((){});
  }
  Future<void> _pay(Map<String,Object?> d) async {
    final db = ref.read(databaseProvider);
    final jobs = await db.rows(
      'SELECT j.*,l.name location_name,COALESCE(l.rate,j.location_rate) live_location_rate FROM mtn_driver_jobs j LEFT JOIN mtn_locations l ON l.id=j.location_id WHERE j.driver_id=? AND j.settled=0 ORDER BY j.job_date',
      [Variable(d['id'])],
    );
    if (jobs.isEmpty) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد سجلات مستحقة'))); return; }
    final selected = <int>{};
    final amount = TextEditingController(text:'0');
    var currency = 'SYP';
    var cashbox = 'GENERAL_SYP';
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, refresh) => AlertDialog(
      title: Text('دفع أجور • ${d['name']}'),
      content: SizedBox(width: 520, child: Column(mainAxisSize: MainAxisSize.min, children: [
        ...jobs.map((j) => CheckboxListTile(
          value: selected.contains(_mtnInt(j['id']) ?? -1),
          title: Text('${j['job_date']} • مهمة ${j['task_qty']} • ${j['location_name']??'بدون موقع'} • سعر المهمة ${_mtnTaskRate(j).toStringAsFixed(2)} • دبو ${j['actual_dabol_qty']}'),
          onChanged: (v) => refresh(() {
            final id = _mtnInt(j['id']);
            if (id == null) return;
            if (v == true) {
              selected.add(id);
            } else {
              selected.remove(id);
            }
            amount.text = _mtnSelectedTasksTotal(jobs, selected).toStringAsFixed(2);
          }),
        )),
        TextField(controller:amount,readOnly:true,decoration:const InputDecoration(labelText:'إجمالي أجر المهمات المحددة')),
        if(selected.isNotEmpty) Text(jobs.where((row)=>selected.contains(_mtnInt(row['id']) ?? -1)).fold<Map<String,double>>({},(map,row){final key='${row['location_name']??'بدون موقع'} • سعر المهمة ${_mtnTaskRate(row).toStringAsFixed(2)}';map[key]=(map[key]??0)+_mtnTaskRate(row);return map;}).entries.map((e)=>'${e.key}: ${e.value.toStringAsFixed(2)}').join('\n'),textAlign:TextAlign.right),
        DropdownButton<String>(value: currency, items: ['SYP', 'USD'].map((x) => DropdownMenuItem(value: x, child: Text(x == 'SYP' ? 'ليرة سورية' : 'دولار أمريكي'))).toList(), onChanged: (x) => refresh(() { currency = x ?? 'SYP'; cashbox = currency == 'USD' ? 'GENERAL_USD' : 'GENERAL_SYP'; })),
        DropdownButton<String>(value: cashbox, items: (currency == 'USD' ? ['GENERAL_USD', 'SHAM_USD'] : ['GENERAL_SYP', 'SHAM_SYP']).map((x) => DropdownMenuItem(value: x, child: Text(x == 'GENERAL_USD' ? 'عام — دولار' : x == 'SHAM_USD' ? 'شام كاش — دولار' : x == 'GENERAL_SYP' ? 'عام — ليرة سورية' : 'شام كاش — ليرة سورية'))).toList(), onChanged: (x) => refresh(() => cashbox = x ?? cashbox)),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('تأكيد الدفع'))],
    )));
    if (ok == true) { try { await db.payDriverJobs(driver: d['id'] as int, jobs: selected.toList(), amount: double.tryParse(amount.text) ?? 0, currency: currency, cashbox: cashbox); } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')))); } }
    amount.dispose();
    setState(() {});
  }
  Future<void> _details(Map<String,Object?> d) async {final db=ref.read(databaseProvider);final jobs=await db.rows('SELECT j.*,v.name vehicle_name,v.plate,l.name location_name,COALESCE(l.rate,j.location_rate) live_location_rate FROM mtn_driver_jobs j LEFT JOIN mtn_vehicles v ON v.id=j.vehicle_id LEFT JOIN mtn_locations l ON l.id=j.location_id WHERE j.driver_id=? ORDER BY j.job_date DESC',[Variable(d['id'])]);final wages=await db.rows('SELECT * FROM mtn_driver_payments WHERE driver_id=? ORDER BY created_at DESC',[Variable(d['id'])]);if(!mounted)return;showDialog<void>(context:context,builder:(c)=>AlertDialog(title:Text('ملف ${d['name']}'),content:SizedBox(width:560,child:ListView(shrinkWrap:true,children:[const Text('سجلات المهمات'),for(final j in jobs)ListTile(title:Text('${j['job_date']} • ${j['vehicle_name']??'بدون سيارة'} • مهمة ${j['task_qty']} • دبو ${j['actual_dabol_qty']}'),subtitle:Text('${j['assistant_name']??'لا يوجد معاون'} • ${j['location_name']??'بدون موقع'} • سعر المهمة ${_mtnTaskRate(j).toStringAsFixed(2)} • ${j['settled']==1?'تمت المحاسبة':'غير محاسب'}'),trailing:j['settled']==1?null:IconButton(tooltip:'تعديل المهمة',icon:const Icon(Icons.edit_outlined),onPressed:()=>_job(null,j))),const Divider(),const Text('الأجور المدفوعة'),for(final w in wages)ListTile(title:Text('${w['amount']} ${w['currency']}'),subtitle:Text('${w['created_at']}'))])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إغلاق'))]));}
  Widget _categories(db,bool revenue)=>FutureBuilder<List<Map<String,Object?>>>(
    future:db.rows(revenue?"SELECT * FROM mtn_revenue_categories WHERE name<>'إيراد مخزون' ORDER BY name":'SELECT * FROM mtn_expense_categories ORDER BY name'),
    builder:(c,s){
      if(!s.hasData)return const Center(child:CircularProgressIndicator());
      final rows=s.data!.where((x)=>x.values.any((v)=>'$v'.toLowerCase().contains(search.text.toLowerCase()))).toList();
      return Column(children:[_searchBox(),Expanded(child:ListView(children:rows.map((x)=>ListTile(
        title:Text('${x['name']}'),
        trailing:IconButton(icon:const Icon(Icons.add_circle_outline),onPressed:()=>revenue&&x['name']=='إيراد MTN'?_distributionMovement(x):_movement(revenue,x)),
      )).toList())),_addButton('إضافة نوع',()=>_category(revenue))]);
    },
  );

  Future<void> _category(bool revenue) async {
    final controller=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('إضافة نوع'),content:_field(controller,'الاسم'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))]));
    if(ok==true&&controller.text.trim().isNotEmpty){
      final db=ref.read(databaseProvider);
      await db.exec('INSERT OR IGNORE INTO ${revenue?'mtn_revenue_categories':'mtn_expense_categories'}(name) VALUES(?)',[Variable(controller.text.trim())]);
      if(!revenue)await db.exec('INSERT OR IGNORE INTO expense_categories(name) VALUES(?)',[Variable(controller.text.trim())]);
    }
    controller.dispose();if(mounted)setState((){});
  }

  Future<void> _movement(bool revenue,Map<String,Object?> category) async {
    final db=ref.read(databaseProvider);
    final amount=TextEditingController(),memo=TextEditingController(),date=TextEditingController(text:DateTime.now().toIso8601String().substring(0,10));
    var currency='SYP',cashbox='GENERAL_SYP';
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,refresh)=>AlertDialog(
      title:Text('${revenue?'إيراد':'مصروف'} ${category['name']}'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        _field(amount,'المبلغ',numeric:true),_field(date,'التاريخ'),_field(memo,'السبب / البيان'),
        DropdownButton<String>(value:currency,items:['SYP','USD'].map((x)=>DropdownMenuItem(value:x,child:Text(x=='SYP'?'ليرة سورية':'دولار أمريكي'))).toList(),onChanged:(x)=>refresh((){currency=x??'SYP';cashbox=currency=='USD'?'GENERAL_USD':'GENERAL_SYP';})),
        DropdownButton<String>(value:cashbox,items:(currency=='USD'?['GENERAL_USD','SHAM_USD']:['GENERAL_SYP','SHAM_SYP']).map((x)=>DropdownMenuItem(value:x,child:Text(x=='GENERAL_USD'?'عام — دولار':x=='SHAM_USD'?'شام كاش — دولار':x=='GENERAL_SYP'?'عام — ليرة سورية':'شام كاش — ليرة سورية'))).toList(),onChanged:(x)=>refresh(()=>cashbox=x??cashbox)),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))],
    )));
    if(ok==true){try{await db.saveMtnMovement(revenue:revenue,category:category['id'] as int,amount:double.tryParse(amount.text)??0,currency:currency,memo:memo.text,date:DateTime.tryParse(date.text),cashbox:cashbox);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}}
    amount.dispose();memo.dispose();date.dispose();if(mounted)setState((){});
  }

  Future<Map<String,Object?>> _distributionPreview(AppDatabase db,int category,String end) async {
    final endDay=DateTime.tryParse(end)?.toIso8601String().substring(0,10)??DateTime.now().toIso8601String().substring(0,10);
    final previous=await db.rows("SELECT date(created_at) day FROM mtn_revenues WHERE category_id=? AND movement_type='مالي' AND date(created_at)<date(?) ORDER BY date(created_at) DESC,id DESC LIMIT 1",[Variable(category),Variable(endDay)]);
    String start;
    if(previous.isNotEmpty){start=(DateTime.parse('${previous.first['day']}').add(const Duration(days:1))).toIso8601String().substring(0,10);}
    else{
      final first=await db.rows('SELECT MIN(job_date) day FROM mtn_driver_jobs WHERE date(job_date)<=date(?)',[Variable(endDay)]);
      start='${first.first['day']??endDay}';
    }
    final trips=await db.rows("SELECT v.id vehicle_id,v.name,v.plate,COUNT(j.id) trip_count FROM mtn_vehicles v LEFT JOIN mtn_driver_jobs j ON j.vehicle_id=v.id AND date(j.job_date)>=date(?) AND date(j.job_date)<=date(?) WHERE v.channel='mtn_regular' GROUP BY v.id ORDER BY v.name",[Variable(start),Variable(endDay)]);
    final total=trips.fold<int>(0,(n,x)=>n+(_mtnInt(x['trip_count'])??0));
    final days=DateTime.parse(endDay).difference(DateTime.parse(start)).inDays+1;
    return {'start':start,'end':endDay,'days':days,'trips':total,'allocations':trips};
  }

  Future<void> _distributionMovement(Map<String,Object?> category) async {
    final db=ref.read(databaseProvider),amount=TextEditingController(),memo=TextEditingController(),date=TextEditingController(text:DateTime.now().toIso8601String().substring(0,10));
    var currency='SYP',cashbox='GENERAL_SYP';
    var preview=_distributionPreview(db,category['id'] as int,date.text);
    final result=await showDialog<Map<String,Object?>>(context:context,builder:(c)=>StatefulBuilder(builder:(c,refresh){
      final value=double.tryParse(amount.text)??0;
      return AlertDialog(title:const Text('توزيع إيراد MTN'),content:SizedBox(width:560,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        _field(amount,'قيمة الإيراد',numeric:true,onChanged:(_)=>refresh((){})),
        _field(date,'تاريخ الإدخال',onChanged:(v)=>refresh(()=>preview=_distributionPreview(db,category['id'] as int,v))),
        _field(memo,'البيان'),
        DropdownButton<String>(value:currency,items:['SYP','USD'].map((x)=>DropdownMenuItem(value:x,child:Text(x=='SYP'?'ليرة سورية':'دولار أمريكي'))).toList(),onChanged:(x)=>refresh((){currency=x??'SYP';cashbox=currency=='USD'?'GENERAL_USD':'GENERAL_SYP';})),
        DropdownButton<String>(value:cashbox,items:(currency=='USD'?['GENERAL_USD','SHAM_USD']:['GENERAL_SYP','SHAM_SYP']).map((x)=>DropdownMenuItem(value:x,child:Text(x=='GENERAL_USD'?'عام — دولار':x=='SHAM_USD'?'شام كاش — دولار':x=='GENERAL_SYP'?'عام — ليرة سورية':'شام كاش — ليرة سورية'))).toList(),onChanged:(x)=>refresh(()=>cashbox=x??cashbox)),
        FutureBuilder<Map<String,Object?>>(future:preview,builder:(c,s){if(!s.hasData)return const LinearProgressIndicator();final p=s.data!,trips=p['allocations'] as List<Map<String,Object?>>;final total=p['trips'] as int;return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[Text('الفترة: ${p['start']} — ${p['end']}  •  ${p['days']} يوم'),Text('إجمالي الرحلات: $total'),if(total==0)const Text('لا توجد مهمات ضمن هذه الفترة؛ لا يمكن حفظ التوزيع',style:TextStyle(color:Colors.red)),for(final row in trips.where((x)=>_mtnInt(x['trip_count'])!>0))Builder(builder:(c){final n=_mtnInt(row['trip_count'])!,ratio=total==0?0:n*100/total;return ListTile(dense:true,title:Text('${row['name']} • ${row['plate']??''}'),subtitle:Text('$n رحلة • ${ratio.toStringAsFixed(2)}%'),trailing:Text('${(value*ratio/100).toStringAsFixed(2)} $currency'));})]);}),
      ]))),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('إلغاء')),FutureBuilder<Map<String,Object?>>(future:preview,builder:(c,s)=>FilledButton(onPressed:s.hasData&&(s.data!['trips'] as int)>0&&value>0?(){Navigator.pop(c,{'preview':s.data,'amount':value,'memo':memo.text,'date':date.text,'currency':currency,'cashbox':cashbox});}:null,child:const Text('حفظ التوزيع')))],);
    }));
    if(result!=null){final p=result['preview'] as Map<String,Object?>,all=p['allocations'] as List<Map<String,Object?>>,total=p['trips'] as int,amt=result['amount'] as double;final alloc=all.where((x)=>_mtnInt(x['trip_count'])!>0).map((x){final n=_mtnInt(x['trip_count'])!,ratio=n*100/total;return <String,Object?>{'vehicle_id':x['vehicle_id'],'trip_count':n,'ratio':ratio,'share':amt*ratio/100};}).toList();
      try{await db.saveMtnRevenueDistribution(category:category['id'] as int,amount:amt,currency:'${result['currency']}',cashbox:'${result['cashbox']}',memo:'${result['memo']}',date:DateTime.parse('${result['date']}'),periodStart:'${p['start']}',allocations:alloc);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}}
    amount.dispose();memo.dispose();date.dispose();if(mounted)setState((){});
  }

  Future<void> _stockRevenue(Map<String,Object?> vehicle) async {
    final db=ref.read(databaseProvider),jobs=await db.rows('SELECT id,job_date,task_qty FROM mtn_driver_jobs WHERE vehicle_id=? ORDER BY job_date DESC',[Variable(vehicle['id'])]),warehouses=await db.rows('SELECT * FROM warehouses ORDER BY name'),products=await db.rows('SELECT id,name,quantity FROM products ORDER BY name');
    if(jobs.isEmpty||warehouses.isEmpty||products.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('يلزم وجود مهمة مرتبطة بالسيارة ومستودع ومادة')));return;}
    final qty=TextEditingController(),date=TextEditingController(text:DateTime.now().toIso8601String().substring(0,10)),memo=TextEditingController();
    int? jobId=jobs.first['id'] as int?,warehouseId=warehouses.first['id'] as int?,productId=products.first['id'] as int?;
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,refresh)=>AlertDialog(title:Text('إيراد مخزون • ${vehicle['name']}'),content:SizedBox(width:500,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButtonFormField<int>(value:jobId,decoration:const InputDecoration(labelText:'المهمة المرتبطة'),items:jobs.map((j)=>DropdownMenuItem(value:j['id'] as int,child:Text('${j['job_date']} • كمية ${j['task_qty']}'))).toList(),onChanged:(x)=>refresh(()=>jobId=x)),
      DropdownButtonFormField<int>(value:warehouseId,decoration:const InputDecoration(labelText:'المستودع'),items:warehouses.map((w)=>DropdownMenuItem(value:w['id'] as int,child:Text('${w['name']}'))).toList(),onChanged:(x)=>refresh(()=>warehouseId=x)),
      DropdownButtonFormField<int>(value:productId,decoration:const InputDecoration(labelText:'المادة'),items:products.map((p)=>DropdownMenuItem(value:p['id'] as int,child:Text('${p['name']} • رصيد ${p['quantity']}'))).toList(),onChanged:(x)=>refresh(()=>productId=x)),
      _field(qty,'الكمية',numeric:true),_field(date,'التاريخ'),_field(memo,'ملاحظة'),
      const Text('يُضاف الإيراد من السيارة إلى المستودع المحدد دون خصمه من المستودع الرئيسي أو التأثير على الصندوق.',style:TextStyle(color:Colors.blueGrey)),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('حفظ'))])));
    final n=double.tryParse(qty.text)??0;
    if(ok==true&&n>0&&jobId!=null&&warehouseId!=null&&productId!=null){await db.exec("INSERT OR IGNORE INTO mtn_revenue_categories(name) VALUES('إيراد مخزون')");final cats=await db.rows("SELECT id FROM mtn_revenue_categories WHERE name='إيراد مخزون'");final catId=cats.first['id'];await db.transaction(()async{
      await db.exec('UPDATE products SET quantity=quantity+? WHERE id=?',[Variable(n),Variable(productId)]);
      await db.exec('INSERT INTO warehouse_product_stock(warehouse_id,product_id,quantity) VALUES(?,?,?) ON CONFLICT(warehouse_id,product_id) DO UPDATE SET quantity=quantity+excluded.quantity',[Variable(warehouseId),Variable(productId),Variable(n)]);
      await db.exec("INSERT INTO mtn_revenues(category_id,amount,currency,memo,created_at,movement_type,product_id,warehouse_id,quantity,vehicle_id,job_id) VALUES(?,0,'SYP',?,?,'مخزون',?,?,?,?,?)",[Variable(catId),Variable(memo.text),Variable(date.text),Variable(productId),Variable(warehouseId),Variable(n),Variable(vehicle['id']),Variable(jobId)]);
    });}
    qty.dispose();date.dispose();memo.dispose();if(mounted)setState((){});
  }

  Widget _statistics(db)=>FutureBuilder<List<Map<String,Object?>>>(
    future:db.rows("SELECT v.id,v.name,v.plate,COALESCE((SELECT COUNT(*) FROM mtn_driver_jobs j WHERE j.vehicle_id=v.id),0) trip_count,COALESCE((SELECT SUM(j.task_qty) FROM mtn_driver_jobs j WHERE j.vehicle_id=v.id),0) task_total,COALESCE((SELECT SUM(j.actual_dabol_qty) FROM mtn_driver_jobs j WHERE j.vehicle_id=v.id),0) dabo_total,COALESCE((SELECT SUM(e.amount) FROM mtn_expenses e JOIN mtn_expense_categories c ON c.id=e.category_id WHERE c.name='مصاريف سيارة - ' || v.name || CASE WHEN COALESCE(v.plate,'')='' THEN '' ELSE ' (' || v.plate || ')' END AND e.currency='SYP'),0) expenses_syp,COALESCE((SELECT SUM(e.amount) FROM mtn_expenses e JOIN mtn_expense_categories c ON c.id=e.category_id WHERE c.name='مصاريف سيارة - ' || v.name || CASE WHEN COALESCE(v.plate,'')='' THEN '' ELSE ' (' || v.plate || ')' END AND e.currency='USD'),0) expenses_usd,COALESCE((SELECT d.ratio FROM mtn_revenue_distributions d WHERE d.vehicle_id=v.id ORDER BY d.revenue_id DESC LIMIT 1),0) last_ratio,COALESCE((SELECT d.share FROM mtn_revenue_distributions d WHERE d.vehicle_id=v.id ORDER BY d.revenue_id DESC LIMIT 1),0) last_share FROM mtn_vehicles v WHERE v.channel='mtn_regular' ORDER BY v.name"),
    builder:(c,s){if(!s.hasData)return const Center(child:CircularProgressIndicator());final rows=s.data!.where((x)=>x.values.any((v)=>'$v'.toLowerCase().contains(search.text.toLowerCase()))).toList();return Column(children:[_searchBox(),Expanded(child:ListView(children:rows.map((x)=>Card(child:ListTile(leading:const Icon(Icons.analytics_outlined),title:Text('${x['name']} • ${x['plate']??''}'),subtitle:Text('الرحلات: ${x['trip_count']} • كمية المهمة: ${x['task_total']} • الدبو: ${x['dabo_total']} • المصاريف: ${x['expenses_syp']} ل.س / ${x['expenses_usd']} USD • آخر حصة: ${x['last_share']} (${(_mtnNum(x['last_ratio'])!.toDouble()).toStringAsFixed(2)}%)'),trailing:IconButton(tooltip:'تصدير PDF',onPressed:()=>_vehiclePdf({'id':x['id'],'name':x['name'],'plate':x['plate']}),icon:const Icon(Icons.picture_as_pdf_outlined))))).toList()))]);},
  );

  Future<void> _vehiclePdf(Map<String,Object?> vehicle) async {
    final db=ref.read(databaseProvider),id=vehicle['id'];
    final stats=(await db.rows("SELECT v.id,v.name,v.plate,v.color,v.model,v.notes,COALESCE((SELECT COUNT(*) FROM mtn_driver_jobs j WHERE j.vehicle_id=v.id),0) trip_count,COALESCE((SELECT SUM(j.task_qty) FROM mtn_driver_jobs j WHERE j.vehicle_id=v.id),0) task_total,COALESCE((SELECT SUM(j.actual_dabol_qty) FROM mtn_driver_jobs j WHERE j.vehicle_id=v.id),0) dabo_total,COALESCE((SELECT SUM(e.amount) FROM mtn_expenses e JOIN mtn_expense_categories c ON c.id=e.category_id WHERE c.name='مصاريف سيارة - ' || v.name || CASE WHEN COALESCE(v.plate,'')='' THEN '' ELSE ' (' || v.plate || ')' END AND e.currency='SYP'),0) expenses_syp,COALESCE((SELECT SUM(e.amount) FROM mtn_expenses e JOIN mtn_expense_categories c ON c.id=e.category_id WHERE c.name='مصاريف سيارة - ' || v.name || CASE WHEN COALESCE(v.plate,'')='' THEN '' ELSE ' (' || v.plate || ')' END AND e.currency='USD'),0) expenses_usd,COALESCE((SELECT d.ratio FROM mtn_revenue_distributions d WHERE d.vehicle_id=v.id ORDER BY d.revenue_id DESC LIMIT 1),0) last_ratio,COALESCE((SELECT d.share FROM mtn_revenue_distributions d WHERE d.vehicle_id=v.id ORDER BY d.revenue_id DESC LIMIT 1),0) last_share FROM mtn_vehicles v WHERE v.id=? AND v.channel='mtn_regular'",[Variable(id)])).first;
    if(stats==null)return;
    final jobs=await db.rows('SELECT j.*,d.name driver_name FROM mtn_driver_jobs j JOIN mtn_drivers d ON d.id=j.driver_id WHERE j.vehicle_id=? ORDER BY j.job_date,j.id',[Variable(id)]);
    final refuels=await db.rows('SELECT job_id,quantity,refuel_date FROM mtn_vehicle_refuels WHERE vehicle_id=? AND job_id IS NOT NULL ORDER BY refuel_date,id',[Variable(id)]);
    final stock=await db.rows("SELECT r.job_id,r.quantity,r.created_at,p.name product_name,w.name warehouse_name FROM mtn_revenues r LEFT JOIN products p ON p.id=r.product_id LEFT JOIN warehouses w ON w.id=r.warehouse_id WHERE r.vehicle_id=? AND r.movement_type='مخزون' ORDER BY r.created_at,r.id",[Variable(id)]);
    final expenses=await db.rows("SELECT e.created_at,e.memo,e.amount,e.currency,e.cashbox FROM mtn_expenses e JOIN mtn_expense_categories c ON c.id=e.category_id WHERE c.name='مصاريف سيارة - ' || ? || CASE WHEN COALESCE(?,'')='' THEN '' ELSE ' (' || ? || ')' END ORDER BY e.created_at,e.id",[Variable(vehicle['name']),Variable(vehicle['plate']),Variable(vehicle['plate'])]);
    final settings=await db.rows('SELECT key,value FROM app_settings');
    await PdfService.showMtnVehiclePreview(context,{...vehicle,'color':stats['color'],'model':stats['model'],'notes':stats['notes']},stats,jobs,refuels,stock,expenses,center:{for(final x in settings)'${x['key']}':x['value']});
  }

  Widget _addButton(String label,VoidCallback onTap)=>Padding(padding:const EdgeInsets.all(10),child:FilledButton.icon(onPressed:onTap,icon:const Icon(Icons.add),label:Text(label)));
  Widget _field(TextEditingController c,String label,{bool numeric=false,ValueChanged<String>? onChanged})=>Padding(padding:const EdgeInsets.symmetric(vertical:4),child:TextField(controller:c,onChanged:onChanged,keyboardType:numeric?const TextInputType.numberWithOptions(decimal:true):TextInputType.text,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder(),isDense:true)));
}
