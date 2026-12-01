/// Version Web : les notifications système Android ne s'appliquent pas.
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  Future<void> initialize() async {}

  Future<void> start() async {}

  Future<void> syncNow() async {}

  Future<bool> areNotificationsEnabled() async => true;

  Future<bool> requestPermission() async => true;

  Future<bool> isChannelBlocked() async => false;

  Future<bool> openNotificationSettings() async => false;
}
