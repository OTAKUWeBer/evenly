import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:system_contact_picker/system_contact_picker.dart';

import '../core/group.dart';
import '../data/app_state.dart';

/// Phones have a system contact picker; computers don't.
bool get canPickContacts => Platform.isAndroid || Platform.isIOS;

class PickedPerson {
  const PickedPerson(this.name, this.photo);
  final String name;
  final Uint8List? photo; // the photo saved in the contact, if the phone shares it
}

/// Opens the phone's own contact picker. The app only ever sees the one
/// contact you tap (no contacts permission is requested), and only its name
/// and photo are kept; the phone number is never read.
Future<PickedPerson?> pickContact(BuildContext context) async {
  const picker = SystemContactPicker();
  final messenger = ScaffoldMessenger.maybeOf(context);
  PickedContact? c;
  try {
    c = await picker.pickContact(fields: const {ContactField.name, ContactField.photo});
  } on PlatformException catch (e) {
    if (e.code != 'unsupported_legacy_fields') return _fail(messenger);
    // Android 9–16 can only share the name without the contacts permission.
    try {
      c = await picker.pickContact(fields: const {ContactField.name});
    } catch (_) {
      return _fail(messenger);
    }
  } catch (_) {
    return _fail(messenger);
  }
  if (c == null) return null; // cancelled
  var name = c.displayName.trim();
  if (name.isEmpty) name = [c.givenName, c.familyName].whereType<String>().join(' ').trim();
  if (name.isEmpty) return null;
  if (name.length > maxName) name = name.substring(0, maxName);
  final photo = c.thumbnail;
  return PickedPerson(name, photo != null && photo.isNotEmpty && photo.length <= AppState.maxPhotoBytes ? photo : null);
}

PickedPerson? _fail(ScaffoldMessengerState? messenger) {
  messenger?.showSnackBar(const SnackBar(content: Text("Couldn't open your contacts. Type the name instead.")));
  return null;
}
