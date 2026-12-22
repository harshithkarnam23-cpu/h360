from unittest import TestCase
from unittest.mock import MagicMock, patch
import worker


def row():
    return {"eventName":"INSERT", "eventID":"event", "dynamodb":{
        "SequenceNumber":"123", "NewImage":{"scanned_epoch":{"N":"100"},
        "hostel_id":{"S":"H"}, "user_id":{"S":"u"}}}}


class Delivery(TestCase):
    @patch("worker.services")
    def test_private_hint(self, services):
        table, msg = MagicMock(), MagicMock()
        services.return_value = table, msg
        table.get_item.return_value={"Item":{"expires":200,"token":"t"}}
        worker.deliver(row(), 101)
        self.assertEqual(msg.Message.call_args.kwargs["data"],
                         {"event":"user_scanned:refresh","event_id":"event"})
        msg.send.assert_called_once()

    @patch("worker.services")
    def test_stale(self, services):
        worker.deliver(row(), 170)
        worker.deliver({"eventName":"MODIFY"}, 101)
        services.assert_not_called()

    @patch("worker.deliver", side_effect=TimeoutError)
    def test_retry(self, deliver):
        self.assertEqual(worker.handler({"Records":[row()]}, None),
                         {"batchItemFailures":[{"itemIdentifier":"123"}]})
