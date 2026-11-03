import Foundation

/// Справочники для демо-режима — копия ответа `GET /api/v1/meta`
/// (обновляется вместе с фикстурами: scripts/export-fixtures.py).
enum DemoMeta {
    static let json = #"""
{
  "regions": [
    {
      "name": "Крым",
      "cities": [
        {
          "name": "Симферополь",
          "lat": 44.952,
          "lon": 34.102
        },
        {
          "name": "Севастополь",
          "lat": 44.616,
          "lon": 33.525
        },
        {
          "name": "Ялта",
          "lat": 44.495,
          "lon": 34.166
        },
        {
          "name": "Евпатория",
          "lat": 45.19,
          "lon": 33.367
        },
        {
          "name": "Феодосия",
          "lat": 45.031,
          "lon": 35.382
        },
        {
          "name": "Керчь",
          "lat": 45.357,
          "lon": 36.468
        },
        {
          "name": "Алушта",
          "lat": 44.676,
          "lon": 34.41
        },
        {
          "name": "Судак",
          "lat": 44.851,
          "lon": 34.975
        }
      ]
    },
    {
      "name": "ДНР",
      "cities": [
        {
          "name": "Донецк",
          "lat": 48.015,
          "lon": 37.802
        },
        {
          "name": "Мариуполь",
          "lat": 47.097,
          "lon": 37.543
        },
        {
          "name": "Макеевка",
          "lat": 48.048,
          "lon": 37.926
        },
        {
          "name": "Горловка",
          "lat": 48.3,
          "lon": 38.05
        },
        {
          "name": "Енакиево",
          "lat": 48.233,
          "lon": 38.211
        },
        {
          "name": "Харцызск",
          "lat": 48.042,
          "lon": 38.15
        }
      ]
    },
    {
      "name": "ЛНР",
      "cities": [
        {
          "name": "Луганск",
          "lat": 48.574,
          "lon": 39.307
        },
        {
          "name": "Алчевск",
          "lat": 48.467,
          "lon": 38.817
        },
        {
          "name": "Северодонецк",
          "lat": 48.948,
          "lon": 38.487
        },
        {
          "name": "Лисичанск",
          "lat": 48.904,
          "lon": 38.442
        },
        {
          "name": "Стаханов",
          "lat": 48.565,
          "lon": 38.648
        },
        {
          "name": "Краснодон",
          "lat": 48.293,
          "lon": 39.738
        }
      ]
    }
  ],
  "categories": [
    {
      "code": "warehouse",
      "title": "Склад и сборка заказов"
    },
    {
      "code": "hospitality",
      "title": "Отели и гостиницы"
    },
    {
      "code": "food",
      "title": "Кафе и рестораны"
    },
    {
      "code": "cleaning",
      "title": "Клининг"
    },
    {
      "code": "retail",
      "title": "Магазины"
    },
    {
      "code": "agro",
      "title": "Сельское хозяйство"
    },
    {
      "code": "construction",
      "title": "Стройка и разнорабочие"
    },
    {
      "code": "promo",
      "title": "Промо и мероприятия"
    },
    {
      "code": "delivery",
      "title": "Доставка"
    }
  ],
  "rules": {
    "free_cancel_hours": 12,
    "max_strikes": 3,
    "checkin_before_min": 30,
    "checkin_after_min": 60,
    "checkin_radius_m": 300,
    "rating_window_days": 7,
    "auto_confirm_after_h": 24,
    "min_book_before_min": 30,
    "min_lead_min": 60,
    "max_ahead_days": 60,
    "min_duration_h": 1,
    "max_duration_h": 16,
    "min_pay": 300,
    "max_pay": 50000,
    "max_slots": 100,
    "max_distance_from_city_km": 40
  },
  "consent_text": "Для работы сервиса мы обрабатываем ваши ФИО, дату рождения, телефон, ИНН, город и геопозицию во время отметки на смене (152-ФЗ «О персональных данных»). Данные используются только для подбора смен, расчётов и связи с вами и не передаются третьим лицам, кроме работодателя смены, на которую вы записались. Отозвать согласие можно в профиле: «Удалить аккаунт».",
  "timezone": "Europe/Moscow",
  "bot_username": "nasmenu_bot",
  "escrow": {
    "enabled": true,
    "required": true,
    "fee_pct": 0,
    "auto_release_h": 24,
    "dispute_window_h": 72,
    "comment_min": 10,
    "comment_max": 1000
  },
  "auth": {
    "methods": [
      "telegram",
      "email",
      "phone",
      "yandex",
      "vk"
    ],
    "otp_length": 6,
    "otp_resend_s": 60
  },
  "dispute_reasons": {
    "worker": [
      {
        "code": "wrong_no_show",
        "title": "Невыход отмечен ошибочно"
      },
      {
        "code": "not_confirmed",
        "title": "Работодатель не подтверждает смену"
      },
      {
        "code": "conditions",
        "title": "Условия не соответствуют описанию"
      },
      {
        "code": "other",
        "title": "Другое"
      }
    ],
    "employer": [
      {
        "code": "not_worked",
        "title": "Исполнитель не работал или ушёл раньше"
      },
      {
        "code": "poor_quality",
        "title": "Работа выполнена плохо"
      },
      {
        "code": "other",
        "title": "Другое"
      }
    ]
  },
  "tax": {
    "forms": [
      {
        "code": "npd",
        "title": "Самозанятый (НПД)"
      },
      {
        "code": "ip",
        "title": "Индивидуальный предприниматель"
      }
    ],
    "my_tax_url": "https://npd.nalog.ru/app/",
    "how_to_register": "Оформите статус самозанятого в приложении «Мой налог» — это бесплатно и занимает 5–10 минут."
  },
  "company": {
    "lookup_enabled": true,
    "legal_forms": [
      {
        "code": "ooo",
        "title": "Юрлицо (ООО, АО)"
      },
      {
        "code": "ip",
        "title": "Индивидуальный предприниматель"
      }
    ],
    "signatory_bases": [
      {
        "code": "charter",
        "title": "Устав",
        "forms": [
          "ooo"
        ]
      },
      {
        "code": "power_of_attorney",
        "title": "Доверенность",
        "forms": [
          "ooo",
          "ip"
        ]
      },
      {
        "code": "egrip",
        "title": "Запись в ЕГРИП (ИП подписывает сам)",
        "forms": [
          "ip"
        ]
      }
    ]
  },
  "wallet": {
    "cards": true,
    "topups": true,
    "topup_min": 1000,
    "sbp": true
  },
  "documents": {
    "offer_version": "2026-11-01",
    "offer_url": "/api/v1/legal/offer",
    "offer_required": true
  },
  "support": {
    "topics": [
      {"code": "payment", "title": "Оплата и выплаты"},
      {"code": "shift", "title": "Смена и запись"},
      {"code": "documents", "title": "Документы"},
      {"code": "account", "title": "Аккаунт и вход"},
      {"code": "other", "title": "Другое"}
    ],
    "message_min": 10,
    "message_max": 2000,
    "contact": "help@nasmenu.ru"
  },
  "push": {"ios": false, "android": false},
  "pricing": {
    "mode": "tariffs",
    "vat_pct": 22.0,
    "new_pair_shifts": 3,
    "free_hire_hours": 300,
    "period_days": 30,
    "tariffs": [
      {
        "code": "start",
        "title": "Старт",
        "monthly": 0,
        "per_point": false,
        "max_points": 1,
        "new_pct": 15,
        "team_pct": 6,
        "guarantee_pct": 5,
        "guarantee_included": false,
        "hire_fee": 15000,
        "audience": "Разовые смены"
      },
      {
        "code": "business",
        "title": "Бизнес",
        "monthly": 4900,
        "per_point": true,
        "max_points": 20,
        "new_pct": 12,
        "team_pct": 3,
        "guarantee_pct": 3,
        "guarantee_included": false,
        "hire_fee": 10000,
        "audience": "От ~55 смен в месяц"
      },
      {
        "code": "network",
        "title": "Сеть",
        "monthly": 14900,
        "per_point": false,
        "max_points": 5,
        "new_pct": 10,
        "team_pct": 2,
        "guarantee_pct": 0,
        "guarantee_included": true,
        "hire_fee": 0,
        "audience": "Сети и склады, до 5 точек"
      }
    ],
    "extras": {
      "instant_payout_pct": 1,
      "urgent_fee": 199,
      "insurance_fee": 29
    },
    "payout_delay_h": 24,
    "early_access_min": 15,
    "contacts_before_h": 2
  }
}
"""#

    static let meta: Meta = {
        do {
            return try SmenaJSON.decoder().decode(Meta.self, from: Data(json.utf8))
        } catch {
            preconditionFailure("Демо-справочник повреждён: \(error)")
        }
    }()
}
