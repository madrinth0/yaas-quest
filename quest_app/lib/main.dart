import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const installer = MethodChannel('yaas/quest_installer');

class Source {
  Source(this.id, this.name, this.url, [this.description = '']);
  final String id, name, url, description;
  Map<String,dynamic> json() => {'id':id,'name':name,'url':url,'description':description};
  factory Source.parse(Map<String,dynamic> j) => Source(
    '\${j['id'] ?? j['name'] ?? 'source'}',
    '\${j['name'] ?? j['display_name'] ?? j['id'] ?? 'Source'}',
    '\${j['url'] ?? j['config_update_url'] ?? ''}',
    '\${j['description'] ?? ''}');
}

class AppEntry {
  AppEntry(this.name,this.package,this.url,this.description,this.version,this.icon,this.source);
  final String name,package,url,description,version,icon,source;
  factory AppEntry.parse(Map<String,dynamic> j,String source) => AppEntry(
    '\${j['name'] ?? j['app_name'] ?? j['title'] ?? 'Unnamed app'}',
    '\${j['package_name'] ?? j['packageName'] ?? ''}',
    '\${j['download_url'] ?? j['downloadUrl'] ?? j['apk_url'] ?? j['url'] ?? ''}',
    '\${j['description'] ?? ''}',
    '\${j['version'] ?? j['version_name'] ?? j['version_code'] ?? ''}',
    '\${j['icon'] ?? j['icon_url'] ?? j['thumbnail'] ?? ''}',source);
}

class Catalog {
  List<Source> sources=[];
  List<AppEntry> apps=[];
  Set<String> favorites={};
  List<String> history=[];
  Map<String,String> errors={};
  Future<void> load() async {
    final p=await SharedPreferences.getInstance();
    sources=(p.getStringList('sources')??[]).map((s)=>Source.parse(jsonDecode(s))).toList();
    favorites=(p.getStringList('favorites')??[]).toSet();
    history=p.getStringList('history')??[];
    if(sources.isEmpty) {
      // These are the two named source templates shown by upstream YAAS.
      // The original repository does not publish their config URLs.
      sources=[Source('vrg-rus','VR Games RUS','','Upstream YAAS template; configure its source URL.'),
        Source('nif','NIF','','Private upstream template; requires authorised access.')];
      await saveSources();
    }
  }
  Future<void> saveSources() async { final p=await SharedPreferences.getInstance(); await p.setStringList('sources',sources.map((s)=>jsonEncode(s.json())).toList()); }
  Future<void> saveFavorites() async { final p=await SharedPreferences.getInstance(); await p.setStringList('favorites',favorites.toList()); }
  Future<void> refresh() async {
    apps=[]; errors.clear();
    for(final s in sources) {
      if(s.url.trim().isEmpty) continue;
      try {
        final r=await http.get(Uri.parse(s.url.trim())).timeout(const Duration(seconds:25));
        if(r.statusCode<200||r.statusCode>=300) throw HttpException('HTTP \${r.statusCode}');
        final data=jsonDecode(utf8.decode(r.bodyBytes));
        if(data is Map && data['layout']!=null) {
          throw const FormatException('This is a YAAS downloader.json descriptor. The FFA and encrypted New Repo native backends are not yet ported to Quest.');
        }
        final rows=data is List ? data : (data is Map ? (data['apps']??data['items']??data['catalog']) : null);
        if(rows is! List) throw const FormatException('Expected a JSON array or apps/items/catalog array.');
        for(final row in rows) { if(row is Map) { final a=AppEntry.parse(Map<String,dynamic>.from(row),s.name); if(a.url.isNotEmpty) apps.add(a); } }
      } catch(e) { errors[s.id]=e.toString(); }
    }
    apps.sort((a,b)=>a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }
}

void main()=>runApp(const YaasQuest());
class YaasQuest extends StatelessWidget {
  const YaasQuest({super.key});
  @override Widget build(BuildContext context)=>MaterialApp(
    title:'YAAS for Quest',debugShowCheckedModeBanner:false,
    theme:ThemeData(useMaterial3:true,brightness:Brightness.dark,
      colorScheme:ColorScheme.fromSeed(seedColor:const Color(0xff8b9cf7),brightness:Brightness.dark),
      scaffoldBackgroundColor:const Color(0xff101116),
      cardTheme:const CardThemeData(color:Color(0xff1a1c24),margin:EdgeInsets.zero)),
    home:const Home());
}

class Home extends StatefulWidget { const Home({super.key}); @override State<Home> createState()=>_HomeState(); }
class _HomeState extends State<Home> {
  final c=Catalog(); final search=TextEditingController();
  int tab=0; bool loading=false; String query='',sort='Name',status='Starting…';
  @override void initState(){super.initState();init();}
  Future<void> init() async {await c.load();await refresh();}
  Future<void> refresh() async {
    if(loading)return; setState(()=>loading=true);
    try {await c.refresh(); status=c.apps.isEmpty?'No catalogue entries. Configure a compatible JSON feed in Sources.':'Loaded \${c.apps.length} apps.';}
    catch(e){status=e.toString();}
    if(mounted)setState(()=>loading=false);
  }
  String key(AppEntry a)=>a.package.isEmpty?a.name:a.package;
  List<AppEntry> get visible {
    var a=c.apps.where((x)=>x.name.toLowerCase().contains(query.toLowerCase())||x.package.toLowerCase().contains(query.toLowerCase())).toList();
    if(tab==2)a=a.where((x)=>c.favorites.contains(key(x))).toList();
    if(sort=='Source')a.sort((x,y)=>x.source.compareTo(y.source));
    else if(sort=='Version')a.sort((x,y)=>y.version.compareTo(x.version));
    else a.sort((x,y)=>x.name.toLowerCase().compareTo(y.name.toLowerCase()));
    return a;
  }
  Future<void> editSource([Source? old]) async {
    final n=TextEditingController(text:old?.name??'');
    final u=TextEditingController(text:old?.url??'');
    final d=TextEditingController(text:old?.description??'');
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(old==null?'Add source':'Configure source'),
      content:SizedBox(width:520,child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:n,decoration:const InputDecoration(labelText:'Name')),
        TextField(controller:u,decoration:const InputDecoration(labelText:'Catalogue JSON URL'),keyboardType:TextInputType.url),
        TextField(controller:d,decoration:const InputDecoration(labelText:'Description')),
        const SizedBox(height:10),
        const Text('Quest currently accepts JSON feeds with an array, or an apps/items/catalog array. YAAS downloader.json FFA and encrypted New Repo support needs the native Rust downloader port.',style:TextStyle(fontSize:12))
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))]));
    if(ok==true&&n.text.trim().isNotEmpty&&mounted){
      final s=Source(old?.id??'custom-\${DateTime.now().millisecondsSinceEpoch}',n.text.trim(),u.text.trim(),d.text.trim());
      setState((){if(old==null)c.sources.add(s);else{final i=c.sources.indexWhere((x)=>x.id==old.id);if(i>=0)c.sources[i]=s;}});
      await c.saveSources();await refresh();
    }
  }
  Future<void> download(AppEntry a) async {
    try {
      final uri=Uri.parse(a.url); if(!['https','http'].contains(uri.scheme))throw const FormatException('Download URL must use HTTP or HTTPS.');
      setState(()=>status='Downloading \${a.name}…');
      final r=await http.get(uri).timeout(const Duration(minutes:10));
      if(r.statusCode<200||r.statusCode>=300)throw HttpException('HTTP \${r.statusCode}');
      if(r.bodyBytes.length<4||r.bodyBytes[0]!=0x50||r.bodyBytes[1]!=0x4b)throw const FormatException('Downloaded file is not an APK/ZIP package.');
      final dir=await getApplicationSupportDirectory();
      final safe=a.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'),'_');
      final file=File('\${dir.path}/$safe.apk');await file.writeAsBytes(r.bodyBytes,flush:true);
      final p=await SharedPreferences.getInstance();final h=p.getStringList('history')??[];h.remove(key(a));h.insert(0,key(a));await p.setStringList('history',h);
      final result=await installer.invokeMethod<String>('installApks',{'paths':[file.path]});
      if(mounted)setState(()=>status=result??'Downloaded. Confirm the Android installer prompt.');
    }catch(e){if(mounted)setState(()=>status=e.toString());}
  }
  void details(AppEntry a) {
    showDialog(context:context,builder:(ctx)=>AlertDialog(title:Text(a.name),
      content:SizedBox(width:520,child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
        if(a.icon.isNotEmpty)Center(child:Image.network(a.icon,height:120,errorBuilder:(_,__,___)=>const Icon(Icons.apps,size:64))),
        if(a.description.isNotEmpty)Padding(padding:const EdgeInsets.only(top:12),child:Text(a.description)),
        const SizedBox(height:12),Text('Package: \${a.package.isEmpty?'Unknown':a.package}'),
        Text('Version: \${a.version.isEmpty?'Unknown':a.version}'),Text('Source: \${a.source}')
      ]))),
      actions:[
        IconButton(onPressed:(){setState(()=>c.favorites.contains(key(a))?c.favorites.remove(key(a)):c.favorites.add(key(a)));c.saveFavorites();Navigator.pop(ctx);},icon:Icon(c.favorites.contains(key(a))?Icons.favorite:Icons.favorite_border)),
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),
        FilledButton.icon(onPressed:(){Navigator.pop(ctx);download(a);},icon:const Icon(Icons.download),label:const Text('Download & install'))
      ]));
  }
  Future<void> localInstall() async {
    final f=await FilePicker.pickFiles(type:FileType.custom,allowedExtensions:['apk']);
    if(f.isEmpty||f.single.path==null)return;
    try{final r=await installer.invokeMethod<String>('installApks',{'paths':[f.single.path!]});if(mounted)setState(()=>status=r??'Install session submitted.');}
    catch(e){if(mounted)setState(()=>status=e.toString());}
  }
  @override void dispose(){search.dispose();super.dispose();}
  @override Widget build(BuildContext context) {
    final pages=[discover(),downloads(),favorites(),sources()];
    return Scaffold(appBar:AppBar(title:const Text('YAAS'),actions:[
      IconButton(onPressed:loading?null:refresh,tooltip:'Refresh',icon:const Icon(Icons.refresh)),
      IconButton(onPressed:localInstall,tooltip:'Install local APK',icon:const Icon(Icons.install_mobile)),const SizedBox(width:8)]),
      body:SafeArea(child:Column(children:[Expanded(child:pages[tab]),
        Container(width:double.infinity,color:Theme.of(context).colorScheme.surfaceContainer,padding:const EdgeInsets.all(10),child:Text(status,maxLines:2,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.bodySmall))])),
      bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),destinations:const[
        NavigationDestination(icon:Icon(Icons.explore_outlined),selectedIcon:Icon(Icons.explore),label:'Discover'),
        NavigationDestination(icon:Icon(Icons.download_outlined),label:'Downloads'),
        NavigationDestination(icon:Icon(Icons.favorite_outline),selectedIcon:Icon(Icons.favorite),label:'Favourites'),
        NavigationDestination(icon:Icon(Icons.source_outlined),selectedIcon:Icon(Icons.source),label:'Sources')]));
  }
  Widget discover()=>Column(children:[
    Padding(padding:const EdgeInsets.all(14),child:TextField(controller:search,onChanged:(v)=>setState(()=>query=v),
      decoration:InputDecoration(prefixIcon:const Icon(Icons.search),hintText:'Search games and apps…',border:OutlineInputBorder(borderRadius:BorderRadius.circular(14))))),
    Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:Row(children:[
      Text('\${visible.length} apps'),const Spacer(),
      DropdownButton<String>(value:sort,underline:const SizedBox(),items:['Name','Version','Source'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>sort=v??'Name'))])),
    Expanded(child:loading&&c.apps.isEmpty?const Center(child:CircularProgressIndicator()):
      visible.isEmpty?empty('No apps to show','Add a compatible catalogue feed in Sources.'):
      GridView.builder(padding:const EdgeInsets.all(14),gridDelegate:const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent:320,mainAxisExtent:108,crossAxisSpacing:10,mainAxisSpacing:10),
        itemCount:visible.length,itemBuilder:(_,i)=>tile(visible[i])))
  ]);
  Widget tile(AppEntry a)=>InkWell(borderRadius:BorderRadius.circular(14),onTap:()=>details(a),child:Card(child:Padding(padding:const EdgeInsets.all(10),child:Row(children:[
    ClipRRect(borderRadius:BorderRadius.circular(10),child:SizedBox(width:64,height:64,child:a.icon.isEmpty?const ColoredBox(color:Color(0xff292c38),child:Icon(Icons.apps,size:32)):Image.network(a.icon,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const Icon(Icons.apps,size:32)))),
    const SizedBox(width:10),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(a.name,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w600)),
      Text(a.source,maxLines:1,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.bodySmall),
      if(a.version.isNotEmpty)Text('v\${a.version}',style:Theme.of(context).textTheme.labelSmall)])),
    const Icon(Icons.chevron_right)]))));
  Widget downloads(){
    final keys=c.history.toSet();final items=c.apps.where((a)=>keys.contains(key(a))).toList();
    return items.isEmpty?empty('No downloads yet','Apps downloaded from the catalogue appear here.'):ListView(padding:const EdgeInsets.all(14),children:items.map(tile).toList());
  }
  Widget favorites(){
    final items=c.apps.where((a)=>c.favorites.contains(key(a))).toList();
    return items.isEmpty?empty('No favourites yet','Open an app and tap the heart to save it.'):ListView(padding:const EdgeInsets.all(14),children:items.map(tile).toList());
  }
  Widget sources()=>ListView(padding:const EdgeInsets.all(16),children:[
    Row(children:[Expanded(child:Text('Catalogue sources',style:Theme.of(context).textTheme.titleLarge)),
      IconButton(onPressed:loading?null:refresh,icon:const Icon(Icons.refresh)),
      IconButton(onPressed:()=>editSource(),icon:const Icon(Icons.add))]),
    const Text('Upstream YAAS names VR Games RUS and NIF as source templates, but does not include their configuration URLs in its public repository. Configure URLs you have access to below.'),
    const SizedBox(height:12),
    ...c.sources.map((s)=>Card(child:ListTile(leading:const Icon(Icons.storage_outlined),title:Text(s.name),
      subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(s.description.isNotEmpty)Text(s.description),Text(s.url.isEmpty?'Not configured':s.url,maxLines:1,overflow:TextOverflow.ellipsis),
        if(c.errors.containsKey(s.id))Text(c.errors[s.id]!,style:TextStyle(color:Theme.of(context).colorScheme.error))]),
      isThreeLine:true,trailing:PopupMenuButton<String>(onSelected:(v)async{
        if(v=='edit')await editSource(s);
        if(v=='remove'){setState(()=>c.sources.removeWhere((x)=>x.id==s.id));await c.saveSources();await refresh();}
      },itemBuilder:(_)=>const[PopupMenuItem(value:'edit',child:Text('Configure')),PopupMenuItem(value:'remove',child:Text('Remove'))]))))
  ]);
  Widget empty(String title,String body)=>Center(child:Padding(padding:const EdgeInsets.all(28),child:Column(mainAxisSize:MainAxisSize.min,children:[
    const Icon(Icons.view_in_ar_outlined,size:54),const SizedBox(height:12),Text(title,style:Theme.of(context).textTheme.titleLarge),
    const SizedBox(height:8),Text(body,textAlign:TextAlign.center)])));
}
