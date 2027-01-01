import Foundation
@testable import MagicKeyCatcher

enum Fixtures {
    /// Create Your Party snapshot: each Imagine Key pass lives in its own shadow root,
    /// which is how the reservation page renders the party checkboxes.
    static let createYourPartyShadowHTML = """
    <!DOCTYPE html>
    <html><body>
      <h1>Create Your Party</h1>
      <p>Magic Key Pass</p>
      <div id="party">
        <com-park-pass>
          <template shadowrootmode="open">
            <label><input type="checkbox" data-visual-id="pass-1111"><span>Taney Imagine Key Pass (1111)</span></label>
          </template>
        </com-park-pass>
        <com-park-pass>
          <template shadowrootmode="open">
            <label><input type="checkbox" data-visual-id="pass-2222"><span>Rocio Imagine Key Pass (2222)</span></label>
          </template>
        </com-park-pass>
        <com-park-pass>
          <template shadowrootmode="open">
            <label><input type="checkbox" data-visual-id="pass-3333"><span>Blake Imagine Key Pass (3333)</span></label>
          </template>
        </com-park-pass>
        <com-park-pass>
          <template shadowrootmode="open">
            <label><input type="checkbox" data-visual-id="pass-4444"><span>Cassidy Imagine Key Pass (4444)</span></label>
          </template>
        </com-park-pass>
      </div>
      <button id="continue">Continue</button>
    </body></html>
    """

    static let createYourPartyHTML = """
    <html><body>
      <h1>Create Your Party</h1>
      <com-checkbox data-visual-id="VID1001" data-sku="MKSKU">Guest Alpha Inspire Key</com-checkbox>
      <com-checkbox data-visual-id="VID1002" data-sku="MKSKU">Guest Bravo Inspire Key</com-checkbox>
      <com-checkbox data-visual-id="VID1003" data-sku="MKSKU">Guest Charlie Inspire Key</com-checkbox>
      <com-checkbox data-visual-id="VID1004" data-sku="MKSKU">Guest Delta Inspire Key</com-checkbox>
    </body></html>
    """

    static let createYourPartyNamesOnlyHTML = """
    <html><body>
      <h1>Create Your Party</h1>
      <div>Guest Alpha</div><div>Inspire Key</div>
      <div>Guest Bravo</div><div>Inspire Key</div>
      <div>Guest Charlie</div><div>Inspire Key</div>
      <div>Guest Delta</div><div>Inspire Key</div>
    </body></html>
    """

    static let visiblePartyText = """
    Create Your Party
    Magic Key Pass
    Alice Nguyen
    Age 3+
    Imagine Key Pass (7868)
    2 of 2 Reservations Available
    Bob Nguyen
    Age 3+
    Imagine Key Pass (7869)
    2 of 2 Reservations Available
    Cara Nguyen
    Age 3+
    Imagine Key Pass (7870)
    2 of 2 Reservations Available
    Drew Nguyen
    Age 3+
    Imagine Key Pass (7416)
    2 of 2 Reservations Available
    """

    static let iframeShadowPartyHTML = """
    <html><body>
      <h1>Create Your Party</h1>
      <iframe>
        <div>Alice Nguyen</div><div>Age 3+</div><div>Imagine Key Pass (7868)</div>
        <div>Bob Nguyen</div><div>Age 3+</div><div>Imagine Key Pass (7869)</div>
      </iframe>
    </body></html>
    """

    static let nestedRequestJSON = """
    {
      "data": {
        "party": {
          "members": [
            {"barcode": "9988776688", "guestName": "Alice Nguyen", "productName": "Imagine Key Pass"},
            {"ticketNumber": "9988776699", "firstName": "Bob", "lastName": "Nguyen", "passName": "Imagine Key Pass"}
          ]
        }
      }
    }
    """

    static let partyAPIJSON = """
    {
      "guests": [
        {"visualId": "VID1001", "sku": "MKSKU", "firstName": "Guest", "lastName": "Alpha", "passType": "Inspire Key"},
        {"visualId": "VID1002", "sku": "MKSKU", "guestName": "Guest Bravo", "passType": "Inspire Key"},
        {"visualId": "VID1003", "sku": "MKSKU", "displayName": "Guest Charlie", "productType": "Inspire Key"},
        {"entitlementId": "VID1004", "productSku": "MKSKU", "passholderName": "Guest Delta", "ticketType": "Inspire Key"}
      ]
    }
    """

    static let publicCalendar = """
    [{
      "calendar-availabilities": [
        {
          "date": "2027-01-09",
          "availability": "cms-key-at-least-one-availability",
          "facilities": [
            {"facilityName": "DLR_CA", "available": true, "blocked": false, "fullyBooked": false},
            {"facilityName": "DLR_DP", "available": false, "blocked": false, "fullyBooked": true}
          ]
        },
        {
          "date": "2027-01-10",
          "availability": "cms-key-no-availability",
          "facilities": [
            {"facilityName": "DLR_CA", "available": false, "blocked": false, "fullyBooked": true},
            {"facilityName": "DLR_DP", "available": false, "blocked": false, "fullyBooked": true}
          ]
        },
        {
          "date": "2027-01-11",
          "availability": "cms-key-all-availability",
          "facilities": [
            {"facilityName": "DLR_CA", "available": true, "blocked": false, "fullyBooked": false},
            {"facilityName": "DLR_DP", "available": true, "blocked": false, "fullyBooked": false}
          ]
        }
      ]
    }]
    """

    static let v2Response = """
    {
      "calendar-availabilities": [
        {
          "date": "2027-02-01",
          "availability": "cms-key-at-least-one-availability",
          "facilities": [
            {"facilityName": "DLR_DP", "available": true, "blocked": false, "fullyBooked": false},
            {"facilityName": "DLR_CA", "available": false, "blocked": false, "fullyBooked": true}
          ]
        }
      ]
    }
    """

    static let v3Response = """
    {
      "availabilities": [
        {
          "date": "2027-03-04",
          "facilityId": "DLR_DP",
          "slots": [{"name": "DAILY", "available": true, "blocked": false, "unavailableReason": "NONE"}]
        },
        {
          "date": "2027-03-04",
          "facilityId": "DLR_CA",
          "slots": [{"name": "DAILY", "available": true, "blocked": false, "unavailableReason": "NONE"}]
        },
        {
          "date": "2027-03-05",
          "facilityId": "DLR_DP",
          "slots": [{"name": "DAILY", "available": false, "blocked": false, "unavailableReason": "NO_INV"}]
        },
        {
          "date": "2027-03-05",
          "facilityId": "DLR_CA",
          "slots": [{"name": "DAILY", "available": false, "blocked": false, "unavailableReason": "EXCEED_SOFT_LIMIT"}]
        }
      ]
    }
    """

    static func calendar(visualId: String, date: String, dl: Bool, dca: Bool) -> PassCalendar {
        let day = DayAvailability(
            date: date,
            parks: [
                "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: dl, blocked: false, fullyBooked: !dl),
                "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: dca, blocked: false, fullyBooked: !dca)
            ]
        )
        return PassCalendar(visualId: visualId, sku: "SKU", days: [date: day])
    }

    static func fourPassCalendars() -> [PassCalendar] {
        let sharedOpen = { (id: String) -> PassCalendar in
            let day11 = DayAvailability(
                date: "2027-01-11",
                parks: [
                    "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: true, blocked: false, fullyBooked: false),
                    "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: true, blocked: false, fullyBooked: false)
                ]
            )
            let day12Open = id != "pass-4"
            let day12 = DayAvailability(
                date: "2027-01-12",
                parks: [
                    "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: day12Open, blocked: false, fullyBooked: !day12Open),
                    "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: true, blocked: false, fullyBooked: false)
                ]
            )
            return PassCalendar(visualId: id, sku: "SKU", days: ["2027-01-11": day11, "2027-01-12": day12])
        }
        return ["pass-1", "pass-2", "pass-3", "pass-4"].map(sharedOpen)
    }
}
