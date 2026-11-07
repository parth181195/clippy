/// What Send did (the toast says it).
sealed class SendResult {
  const SendResult();
}

class Sent extends SendResult {
  const Sent(this.phone);
  final String phone;
}

class Queued extends SendResult {
  const Queued(this.phone);
  final String phone;
}

class Refused extends SendResult {
  const Refused(this.message);
  final String message;
}

class Transferring extends SendResult {
  const Transferring(this.transferId, this.phone);
  final String transferId, phone;
}

/// What the desktop can know about one clip and the phone (plan 5 Call 7):
/// phones acknowledge only HELLO, so "sent", never "delivered".
sealed class Delivery {
  const Delivery();
}

class Sending extends Delivery {
  const Sending(this.phone);
  final String phone;
}

class SentTo extends Delivery {
  const SentTo(this.phone, this.atMs);
  final String phone;
  final int atMs;
}

class WaitingFor extends Delivery {
  const WaitingFor(this.phone);
  final String phone;
}

class NotDelivered extends Delivery {
  const NotDelivered(this.phone, this.reason);
  final String phone, reason;
}

class NeverSyncs extends Delivery {
  const NeverSyncs();
}

class TooBigToAutoSync extends Delivery {
  const TooBigToAutoSync();
}
