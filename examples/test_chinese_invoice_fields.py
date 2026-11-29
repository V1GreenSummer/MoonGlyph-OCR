import unittest

from chinese_invoice_fields import extract


def region(text, left=0, top=0, right=100, bottom=20):
    return {"text": text, "bounds": {"left": left, "top": top, "right": right, "bottom": bottom}}


class ChineseInvoiceFieldsTest(unittest.TestCase):
    def test_code_and_number_on_one_line_preserve_leading_zeroes(self):
        lines = [region("发票代码：０１２３４５６７８９　发票号码：００１２３４５６")]
        self.assertEqual(extract(lines), {"发票代码": "0123456789", "发票号码": "00123456"})

    def test_links_value_offset_from_printed_label(self):
        lines = [region("印刷序号："), region("01234 56789", 140, 11, 245, 31)]
        self.assertEqual(extract(lines), {"印刷序号": "0123456789"})

    def test_intervening_order_number_label_blocks_link(self):
        lines = [
            region("发票号码："), region("订单号：", 99, 0, 189, 20),
            region("01234567", 198, 0, 278, 20),
        ]
        self.assertEqual(extract(lines), {})

    def test_competing_values_and_historical_fields(self):
        lines = [
            region("原发票号码：00123456"), region("身份证件号码：12345678"),
            region("发票号码：00123457"), region("发票号码：00123458"),
            region("订单号：987654321234"), region("条形码：012345678900123457"),
        ]
        self.assertEqual(extract(lines), {})

    def test_rail_serial_requires_context_and_one_candidate(self):
        serial = region("001H012345")
        partial = [serial, region("G1234"), region("北京站"), region("上海站")]
        complete = [*partial, region("02车012A号")]
        self.assertEqual(extract(partial), {})
        self.assertEqual(extract(complete), {"车票号": "001H012345"})
        self.assertEqual(extract([*complete, region("002A012345")]), {})

    def test_electronic_air_ticket_and_other_identifiers(self):
        lines = [
            region("电子客票号码：012-0012345678"), region("票据代码：00102"),
            region("票据号码：00123457"),
            region("发票号码：00000001234567891234"),
        ]
        self.assertEqual(extract(lines), {
            "电子客票号码": "0120012345678",
            "票据代码": "00102",
            "票据号码": "00123457",
            "发票号码": "00000001234567891234",
        })

    def test_short_labels_and_electronic_receipts(self):
        lines = [
            region("电子票据代码：012345678"), region("电子票据号码：0123456789"),
            region("发票号：0012345678"), region("票据号：00123456"),
            region("医保发票号：72123456"), region("原电子票据号码：9123456789"),
            region("校对票据号：90123456"),
        ]
        self.assertEqual(extract(lines), {
            "电子票据代码": "012345678",
            "电子票据号码": "0123456789",
            "发票号码": "0012345678",
            "票据号码": "00123456",
        })

    def test_combined_line_stops_at_the_next_labeled_field(self):
        self.assertEqual(
            extract([region("发票号：0012345678 收费时间：2025-01-02 14:36")]),
            {"发票号码": "0012345678"},
        )
        self.assertEqual(
            extract([region("发票号：收费时间："), region("20250102", 140, 0, 245, 20)]),
            {},
        )


if __name__ == "__main__":
    unittest.main()
