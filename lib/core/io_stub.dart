import 'dart:typed_data';

class File {
  File(String path);

  String get path => '';

  Future<Uint8List> readAsBytes() async => Uint8List(0);
  Future<void> writeAsBytes(List<int> bytes, {bool flush = false}) async {}
  Future<void> delete() async {}
  Future<bool> exists() async => false;
  Future<int> length() async => 0;
}

class Directory {
  Directory(String path);

  String get path => '';

  Future<Directory> create({bool recursive = false}) async => this;
  Future<bool> exists() async => false;
}
