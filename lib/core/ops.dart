/// Every change to a group is an [Op]. A group *is* its set of ops.
///
/// Why this works without a server: ops are never edited or removed, only
/// added. Syncing two devices is a set union of their ops, and every device
/// replays the ops in the same total order (clock, device, id), so devices
/// that hold the same ops always compute the same group state, no matter in
/// which order the ops arrived.
library;

class OpType {
  static const group = 'group'; // {name?, currency?, emoji?}            last write wins per field
  static const member = 'member'; // {id, name?, archived?}             last write wins per field
  static const expense = 'expense'; // full expense record, see Expense  last write wins
  static const settle = 'settle'; // {id, from, to, amount, date}        last write wins
  static const delete = 'delete'; // {id} of an expense/settlement       newest of edit/delete wins
}

class Op implements Comparable<Op> {
  const Op({
    required this.id,
    required this.group,
    required this.device,
    required this.clock,
    required this.time,
    required this.type,
    required this.data,
  });

  final String id; // unique (uuid v4)
  final String group; // group id
  final String device; // id of the device that made the change
  final int clock; // Lamport clock: orders ops causally across devices
  final int time; // wall clock (ms since epoch), for display only
  final String type;
  final Map<String, dynamic> data;

  @override
  int compareTo(Op other) {
    final c = clock.compareTo(other.clock);
    if (c != 0) return c;
    final d = device.compareTo(other.device);
    if (d != 0) return d;
    return id.compareTo(other.id);
  }

  // Short keys keep share links small.
  Map<String, dynamic> toJson() => {'i': id, 'g': group, 'd': device, 'c': clock, 't': time, 'k': type, 'x': data};

  factory Op.fromJson(Map<String, dynamic> j) => Op(
    id: j['i'] as String,
    group: j['g'] as String,
    device: j['d'] as String,
    clock: (j['c'] as num).toInt(),
    time: (j['t'] as num).toInt(),
    type: j['k'] as String,
    data: Map<String, dynamic>.from(j['x'] as Map),
  );
}
