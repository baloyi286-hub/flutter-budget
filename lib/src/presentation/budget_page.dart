import 'dart:convert';
import 'dart:html' as html;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../domain/budget_item.dart';
import '../domain/budget_service.dart';
import 'groceries_page.dart';
import '../data/budget_push_notifications.dart';

const _blue = Color(0xFF1976D2);
const _deepBlue = Color(0xFF145FA8);
const _orange = Color(0xFFFF654E);

class BudgetPage extends StatefulWidget {
  const BudgetPage({super.key, required this.service, required this.onSignedOut});
  final BudgetService service;
  final VoidCallback onSignedOut;
  @override State<BudgetPage> createState() => _BudgetPageState();
}

class _BudgetPageState extends State<BudgetPage> {
  final _money = NumberFormat.currency(locale:'en_ZA',symbol:'R',decimalDigits:0);
  int _tab=0;
  bool _rollingOver=false;
  @override void initState(){
    super.initState();
    widget.service.addListener(_refresh);
    WidgetsBinding.instance.addPostFrameCallback((_) async{
      try{await BudgetPushNotifications.restoreExisting();}catch(_){}
      await _checkReminders();
    });
  }
  @override void dispose(){widget.service.removeListener(_refresh);super.dispose();}
  void _refresh()=>setState((){});

  @override Widget build(BuildContext context){
    final s=widget.service;
    return Scaffold(
      appBar:AppBar(
        title:Text(_tab==0?'MONTHLY BUDGET':'GROCERIES',style:const TextStyle(fontWeight:FontWeight.w700,letterSpacing:2)),
        actions:[
          if(_tab==0)IconButton(tooltip:'Test notifications',onPressed:_testNotification,icon:const Icon(Icons.notifications_active_outlined)),
          if(_tab==0)IconButton(
            tooltip:'Roll over to next month',
            onPressed:_rollingOver?null:_rolloverDialog,
            icon:const Icon(Icons.event_repeat),
          ),
          if(_tab==0)IconButton(tooltip:'History',onPressed:_showHistory,icon:const Icon(Icons.history)),
          PopupMenuButton<String>(
            tooltip:'Account',
            icon:const Icon(Icons.account_circle_outlined),
            onSelected:(value){if(value=='logout')_signOut();},
            itemBuilder:(context)=>const [PopupMenuItem(value:'logout',child:Row(children:[Icon(Icons.logout),SizedBox(width:10),Text('Sign out')]))],
          ),
          const SizedBox(width:6),
        ],
      ),
      bottomNavigationBar:NavigationBar(
        selectedIndex:_tab,
        onDestinationSelected:(v)=>setState(()=>_tab=v),
        destinations:const [
          NavigationDestination(icon:Icon(Icons.account_balance_wallet_outlined),selectedIcon:Icon(Icons.account_balance_wallet),label:'Monthly Budget'),
          NavigationDestination(icon:Icon(Icons.shopping_cart_outlined),selectedIcon:Icon(Icons.shopping_cart),label:'Groceries'),
        ],
      ),
      floatingActionButton:_tab==0?FloatingActionButton(
        backgroundColor:_orange,foregroundColor:Colors.white,
        onPressed:_addItem,child:const Icon(Icons.add),
      ):null,
      body:_tab==1?const GroceriesPage():RefreshIndicator(
        onRefresh:() async{await s.refreshFromCloud();await _checkReminders();},
        child:Center(child:ConstrainedBox(
        constraints:const BoxConstraints(maxWidth:900),
        child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.fromLTRB(16,22,16,90),children:[
          _Hero(month:s.monthTitle,total:s.dueTotal+s.paidTotal,money:_money),
          const SizedBox(height:10),
          Align(
            alignment:Alignment.centerRight,
            child:OutlinedButton.icon(
              onPressed:_rollingOver?null:_rolloverDialog,
              icon:_rollingOver
                ?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2))
                :const Icon(Icons.event_repeat),
              label:Text(_rollingOver?'Rolling over...':'Roll Over'),
            ),
          ),
          const SizedBox(height:18),
          _BudgetGroup(
            title:s.monthTitle.toUpperCase(),
            total:s.dueTotal,
            money:_money,
            children:BudgetCategory.values.expand((category){
              final items=s.itemsFor(category,paid:false);
              if(items.isEmpty)return <Widget>[];
              return <Widget>[_BudgetCard(
                title:category.label.toUpperCase(),items:items,
                total:items.fold(0,(sum,e)=>sum+e.amount),money:_money,checked:false,
                onChanged:(i,v)=>s.togglePaid(i,v),onDelete:s.deleteItem,onEdit:_editItem,
              )];
            }).toList(),
          ),
          if(s.paidItems.isNotEmpty)...[
            const SizedBox(height:22),
            _BudgetGroup(
              title:'PAID',
              total:s.paidTotal,
              money:_money,
              paid:true,
              children:BudgetCategory.values.expand((category){
                final items=s.itemsFor(category,paid:true);
                if(items.isEmpty)return <Widget>[];
                return <Widget>[_BudgetCard(
                  title:category.label.toUpperCase(),items:items,
                  total:items.fold(0,(sum,e)=>sum+e.amount),money:_money,checked:true,
                  onChanged:(i,v)=>s.togglePaid(i,v),onDelete:s.deleteItem,onEdit:_editItem,
                )];
              }).toList(),
            ),
          ],
        ]),
      )),
      ),
    );
  }

  Future<void> _rolloverDialog() async{
    if(_rollingOver)return;
    final service=widget.service;
    final from=service.monthTitle;
    final to=DateFormat('MMMM yyyy').format(service.nextRolloverMonth);
    final items=[...service.dueItems,...service.paidItems];
    final confirmed=await showDialog<bool>(
      context:context,
      builder:(dialogContext)=>AlertDialog(
        title:const Text('Roll over budget?'),
        content:Text(
          'Archive $from and copy ${items.length} non-deleted items into $to? '
          'All copied items will be marked unpaid. Their amounts, categories, '
          'notes, dates and reminders will stay the same. '
          'This will not overwrite an existing $to budget.',
        ),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(dialogContext,false),
            child:const Text('Cancel')),
          FilledButton.icon(
            onPressed:()=>Navigator.pop(dialogContext,true),
            icon:const Icon(Icons.event_repeat),
            label:const Text('Confirm rollover'),
          ),
        ],
      ),
    );
    if(confirmed!=true||!mounted)return;
    setState(()=>_rollingOver=true);
    try{
      final count=await service.rolloverNow();
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:Text('Rolled $count items into $to. The $from budget is archived.'),
        ));
      }
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:Text('Rollover not completed: $e'),
        duration:const Duration(seconds:8),
      ));
    }finally{
      if(mounted)setState(()=>_rollingOver=false);
    }
  }

  Future<void> _signOut() async{
    final confirmed=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:const Text('Sign out?'),
      content:const Text('Your budget is saved to your account. You can sign in again on this or another device.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Sign out'))],
    ));
    if(confirmed!=true)return;
    await widget.service.syncNow();
    await BudgetPushNotifications.removeOnSignOut();
    await Supabase.instance.client.auth.signOut();
    widget.onSignedOut();
  }

  Future<void> _addItem() async=>_itemDialog();

  Future<void> _editItem(BudgetItem item) async=>_itemDialog(item:item);

  Future<void> _itemDialog({BudgetItem? item}) async{
    final name=TextEditingController(text:item?.name??'');
    final amount=TextEditingController(text:item==null?'':item.amount.toStringAsFixed(item.amount.truncateToDouble()==item.amount?0:2));
    final note=TextEditingController(text:item?.note??'');
    final day=TextEditingController(text:item?.monthDay?.toString()??'');
    var category=item?.category??BudgetCategory.responsibilities;
    var reminderEnabled=item?.reminderEnabled??false;
    var reminderDaysBefore=item?.reminderDaysBefore??1;
    final ok=await showDialog<bool>(context:context,builder:(context)=>StatefulBuilder(builder:(context,setDialogState)=>AlertDialog(
      title:Text(item==null?'Add budget item':'Edit budget item'),
      content:SizedBox(width:400,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:name,decoration:const InputDecoration(labelText:'Item')),
        const SizedBox(height:12),
        TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount (R)')),
        const SizedBox(height:12),
        DropdownButtonFormField<BudgetCategory>(value:category,decoration:const InputDecoration(labelText:'Category'),items:BudgetCategory.values.map((e)=>DropdownMenuItem(value:e,child:Text(e.label))).toList(),onChanged:(v){if(v!=null)setDialogState(()=>category=v);}),
        ...[
          const SizedBox(height:12),
          TextField(controller:day,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Day of month',hintText:'e.g. 25, 26 or 27')),
          const SizedBox(height:8),
          SwitchListTile(
            contentPadding:EdgeInsets.zero,
            title:const Text('Payment reminder'),
            subtitle:const Text('Notify me before this payment goes off'),
            value:reminderEnabled,
            onChanged:(v) async{
              if(v){
                try{
                  await BudgetPushNotifications.enable();
                }catch(e){
                  if(mounted)ScaffoldMessenger.of(this.context).showSnackBar(
                    SnackBar(content:Text('Background notifications not enabled: $e')));
                }
              }
              if(context.mounted)setDialogState(()=>reminderEnabled=v);
            },
          ),
          if(reminderEnabled)DropdownButtonFormField<int>(
            value:reminderDaysBefore,
            decoration:const InputDecoration(labelText:'Remind me'),
            items:const [
              DropdownMenuItem(value:0,child:Text('On the day')),
              DropdownMenuItem(value:1,child:Text('1 day before')),
              DropdownMenuItem(value:2,child:Text('2 days before')),
              DropdownMenuItem(value:3,child:Text('3 days before')),
              DropdownMenuItem(value:7,child:Text('7 days before')),
            ],
            onChanged:(v){if(v!=null)setDialogState(()=>reminderDaysBefore=v);},
          ),
        ],
        const SizedBox(height:12),
        TextField(controller:note,decoration:const InputDecoration(labelText:'Note (optional)')),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(context,true),child:Text(item==null?'Add':'Save'))],
    )));
    final value=double.tryParse(amount.text);
    final monthDay=day.text.trim().isEmpty?null:int.tryParse(day.text);
    if(ok!=true||name.text.trim().isEmpty||value==null||value<0)return;
    if((category.needsDay||reminderEnabled)&&(monthDay==null||monthDay<1||monthDay>31)){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Enter a valid day of the month (1-31).')));
      return;
    }
    if(item==null){await widget.service.addItem(name.text.trim(),value,note.text.trim(),category,monthDay,reminderEnabled,reminderDaysBefore);}
    else{await widget.service.editItem(item,name.text.trim(),value,note.text.trim(),category,monthDay,reminderEnabled,reminderDaysBefore);}
    await _checkReminders();
  }

  Future<void> _testNotification() async{
    try{
      final sent=await BudgetPushNotifications.sendTest();
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('Background Web Push test sent to $sent device(s). You can close the app for future payment reminders.')));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('Background push setup failed: $e. On iPhone open the installed Home Screen app and allow notifications.'),duration:const Duration(seconds:9)));
    }
  }

  Future<void> _checkReminders() async{
    // The server is responsible for subscribed devices; avoid duplicate alerts.
    if(await BudgetPushNotifications.hasExisting)return;
    if(html.Notification.permission!='granted')return;
    final now=DateTime.now();
    final today=DateTime(now.year,now.month,now.day);
    for(final item in widget.service.dueItems){
      if(!item.reminderEnabled||item.monthDay==null)continue;
      final lastDay=DateTime(widget.service.cycleMonth.year,widget.service.cycleMonth.month+1,0).day;
      final billDay=item.monthDay!.clamp(1,lastDay);
      final billDate=DateTime(widget.service.cycleMonth.year,widget.service.cycleMonth.month,billDay);
      final remindDate=billDate.subtract(Duration(days:item.reminderDaysBefore));
      if(today.isBefore(remindDate)||today.isAfter(billDate))continue;
      final key='budget_reminder_${widget.service.cycleMonth.year}_${widget.service.cycleMonth.month}_${item.id}_${item.reminderDaysBefore}';
      if(html.window.localStorage[key]=='sent')continue;
      final when=item.reminderDaysBefore==0?'today':'on ${DateFormat('d MMM').format(billDate)}';
      html.Notification('Payment reminder',body:'${item.name} - ${_money.format(item.amount)} goes off $when.');
      html.window.localStorage[key]='sent';
    }
  }

  void _showHistory()=>showDialog<void>(context:context,builder:(context)=>AlertDialog(
    title:const Text('Budget history'),
    content:SizedBox(width:600,height:420,child:widget.service.history.isEmpty
      ?const Center(child:Text('No archived months yet.'))
      :ListView(children:widget.service.history.reversed.map((e)=>SelectableText(e)).toList())),
    actions:[
      if(widget.service.history.isNotEmpty)TextButton.icon(onPressed:_exportHistory,icon:const Icon(Icons.download),label:const Text('Export .txt')),
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Close')),
    ],
  ));

  void _exportHistory(){
    final blob=html.Blob([utf8.encode(widget.service.history.join('\\n'))],'text/plain');
    final url=html.Url.createObjectUrlFromBlob(blob);
    html.AnchorElement(href:url)..setAttribute('download','budget_history.txt')..click();
    html.Url.revokeObjectUrl(url);
  }
}

class _Hero extends StatelessWidget{
  const _Hero({required this.month,required this.total,required this.money});
  final String month;final double total;final NumberFormat money;
  @override Widget build(BuildContext context)=>Container(
    decoration:BoxDecoration(
      gradient:const LinearGradient(colors:[_blue,_deepBlue],begin:Alignment.topLeft,end:Alignment.bottomRight),
      borderRadius:BorderRadius.circular(8),
      boxShadow:const [BoxShadow(blurRadius:10,offset:Offset(0,4),color:Color(0x22000000))],
    ),
    padding:const EdgeInsets.symmetric(horizontal:22,vertical:26),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(month.toUpperCase(),style:const TextStyle(color:Colors.white70,fontSize:14,fontWeight:FontWeight.w700,letterSpacing:2)),
      const SizedBox(height:8),
      Text(money.format(total),style:const TextStyle(color:Colors.white,fontSize:38,fontWeight:FontWeight.w300)),
      const SizedBox(height:3),
      const Text('MONTHLY BUDGET',style:TextStyle(color:Colors.white70,fontSize:12,letterSpacing:2)),
    ]),
  );
}

class _BudgetGroup extends StatelessWidget{
  const _BudgetGroup({required this.title,required this.total,required this.money,required this.children,this.paid=false});
  final String title;
  final double total;
  final NumberFormat money;
  final List<Widget> children;
  final bool paid;

  @override Widget build(BuildContext context)=>Container(
    decoration:BoxDecoration(
      color:Colors.white,
      borderRadius:BorderRadius.circular(10),
      border:Border.all(color:const Color(0xFFD9E3EC)),
      boxShadow:const [BoxShadow(blurRadius:8,offset:Offset(0,3),color:Color(0x14000000))],
    ),
    clipBehavior:Clip.antiAlias,
    child:Column(children:[
      Container(
        width:double.infinity,
        color:paid?Colors.green:_deepBlue,
        padding:const EdgeInsets.symmetric(horizontal:20,vertical:18),
        child:Text(title,style:const TextStyle(color:Colors.white,fontSize:20,fontWeight:FontWeight.w800,letterSpacing:1.5)),
      ),
      Padding(
        padding:const EdgeInsets.all(12),
        child:Column(children:children.map((child)=>Padding(padding:const EdgeInsets.only(bottom:12),child:child)).toList()),
      ),
      Container(
        color:paid?Colors.green:const Color(0xFFE8F1FA),
        padding:const EdgeInsets.symmetric(horizontal:20,vertical:18),
        child:Row(children:[
          Expanded(child:Text('OVERALL TOTAL',style:TextStyle(color:paid?Colors.white:_deepBlue,fontSize:16,fontWeight:FontWeight.w900,letterSpacing:1.2))),
          Text(money.format(total),style:TextStyle(color:paid?Colors.white:_deepBlue,fontSize:22,fontWeight:FontWeight.w900)),
        ]),
      ),
    ]),
  );
}

class _BudgetCard extends StatelessWidget{
  const _BudgetCard({required this.title,required this.items,required this.total,required this.money,required this.checked,required this.onChanged,required this.onDelete,required this.onEdit});
  final String title;final List<BudgetItem> items;final double total;final NumberFormat money;final bool checked;
  final Future<void> Function(BudgetItem,bool) onChanged;final Future<void> Function(BudgetItem) onDelete;final Future<void> Function(BudgetItem) onEdit;

  @override Widget build(BuildContext context)=>Card(
    clipBehavior:Clip.antiAlias,margin:EdgeInsets.zero,
    child:Column(children:[
      Container(
        color:_blue,padding:const EdgeInsets.symmetric(horizontal:18,vertical:15),
        child:Row(children:[
          Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w700,letterSpacing:1.5))),
          Text('${items.length} ITEMS',style:const TextStyle(color:Colors.white70,fontSize:11,fontWeight:FontWeight.w600)),
        ]),
      ),
      if(items.isEmpty)const Padding(padding:EdgeInsets.all(28),child:Text('No items'))
      else ...items.map(_row),
      Container(
        color:const Color(0xFFF2F7FC),padding:const EdgeInsets.all(18),
        child:Row(children:[
          const Expanded(child:Text('TOTAL',style:TextStyle(color:_deepBlue,fontWeight:FontWeight.w800,letterSpacing:1.5))),
          Text(money.format(total),style:const TextStyle(color:_deepBlue,fontSize:19,fontWeight:FontWeight.w800)),
        ]),
      ),
    ]),
  );

  String _suffix(int day){if(day>=11&&day<=13)return 'th';switch(day%10){case 1:return 'st';case 2:return 'nd';case 3:return 'rd';default:return 'th';}}

  Widget _row(BudgetItem item)=>Container(
    decoration:const BoxDecoration(border:Border(bottom:BorderSide(color:Color(0xFFE3EAF1)))),
    padding:const EdgeInsets.symmetric(horizontal:8,vertical:7),
    child:Row(children:[
      Checkbox(activeColor:_orange,value:checked,onChanged:(v)=>onChanged(item,v??false)),
      Expanded(flex:5,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(item.name,style:TextStyle(color:checked?const Color(0xFF718096):const Color(0xFF263746),fontWeight:FontWeight.w600,decoration:checked?TextDecoration.lineThrough:null)),
        if(item.monthDay!=null)Text('Goes off on the ${item.monthDay}${_suffix(item.monthDay!)}${item.reminderEnabled?' • Reminder ${item.reminderDaysBefore==0?'same day':'${item.reminderDaysBefore}d before'}':''}',style:const TextStyle(color:Color(0xFF1976D2),fontSize:12,fontWeight:FontWeight.w600)),
        if(item.note.isNotEmpty)Text(item.note,style:const TextStyle(color:Color(0xFF8A9BAD),fontSize:12)),
      ])),
      Expanded(flex:2,child:Text(money.format(item.amount),textAlign:TextAlign.right,style:const TextStyle(color:Color(0xFF263746),fontWeight:FontWeight.w600))),
      IconButton(tooltip:'Edit',color:_blue,icon:const Icon(Icons.edit_outlined,size:20),onPressed:()=>onEdit(item)),
      IconButton(tooltip:checked?'Move back':'Delete',color:checked?_blue:const Color(0xFF8A9BAD),icon:Icon(checked?Icons.undo:Icons.delete_outline,size:20),onPressed:()=>checked?onChanged(item,false):onDelete(item)),
    ]),
  );
}
