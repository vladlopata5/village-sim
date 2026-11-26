# Отказ от памяти: оставшиеся зависимости

Аудит 26.11.2026. Это список следующей работы; перечисленные компоненты сейчас не удалены.

## Выполнено в этом этапе

Из «Конкуренции» удалены шесть memory.add. У истории остаются четыре прежних вида
мудлетов и обязательный чат, без новых счётчиков или состояний. social.old_grudge
получило enabled=false. Новые 10 фоновых и 6 сюжетных определений не читают и
не записывают память. Алгоритмы обоих новых обработчиков сохранены.

## Старые каталоги

После изменения загружаются 49 старых определений; 30 активны. Из них 22 содержат
32 memory.add. Активных определений с memory.reinforce или fact memories нет.
Ниже посчитаны декларации эффектов, включая вероятностные группы, а не число
гарантированно создаваемых записей на срабатывание.

| Файл | Активных определений, создающих память | Эффектов memory.add |
|---|---:|---:|
| assets/events/skill_progress.json | 1 | 1 |
| assets/events/social_success_envy.json | 1 | 1 |
| assets/events/catalog_expansion.json | 10 | 16 |
| assets/events/construction_completed.json | 1 | 1 |
| assets/events/meal_completed.json | 1 | 1 |
| assets/events/social_work_meal.json | 8 | 12 |

Активные определения, которые потребуется адаптировать до удаления хранилища:

- assets/events/skill_progress.json: `personal.skill_progress`.
- assets/events/social_success_envy.json: `social.success_envy`.
- assets/events/catalog_expansion.json: `social.success_admiration`, `social.warm_sympathy`, `social.rough_conversation`, `social.character_contrast`, `personal.skill_progress_advanced`, `social.awkward_conversation`, `social.bad_conversation`, `social.empty_conversation`, `social.one_sided_interest`, `social.misunderstood_conversation`.
- assets/events/construction_completed.json: `personal.construction_finished`.
- assets/events/meal_completed.json: `personal.well_fed`.
- assets/events/social_work_meal.json: `social.work_pleasant_encounter`, `social.work_kind_word`, `social.work_failed_praise`, `social.work_argument`, `social.meal_pleasant_company`, `social.meal_treat`, `social.meal_persistent_host`, `social.meal_last_piece`.

Восемь действующих повествовательных определений открытий зданий в
assets/events/building_unlocks.json память не создают. Механика открытий и наград
не зависит от памяти. Их не нужно отключать ради удаления MemoryStore.

Архивные читатели памяти — social.old_grudge и восемь уже отключённых переходов
уровней отношений. У old_grudge сохранена архивная декларация memory.reinforce.
EventCatalog.load_data валидирует все определения независимо от enabled и
собирает запросы _collect_requests со всех определений. Поэтому при старом
социальном канале запрос memories остаётся даже без активного читателя.
Удаление схемы до очистки/адаптации архива сломает его валидацию.

## Компоненты следующего удаления

| Компонент | Текущая зависимость | Что понадобится сделать |
|---|---|---|
| scripts/resident_data.gd | preload MemoryStore, поле memories, создание в _init | Удалить только после перевода всех обращений |
| scripts/memory_store.gd и UID | Записи, сила, permanent, версии, merge, reinforce/weaken/remove, сигнал changed | Удалить класс и его отдельные тесты после удаления потребителей |
| scripts/event_effect_executor.gd | Подготовка/проверка/commit memory.add и memory.reinforce; версии и уведомления | Убрать ветви памяти с сохранением атомарности мудлетов, opinion, чата и летописи |
| scripts/event_catalog.gd | Схемы memory-эффектов, валидация, зависимости fact memories | Сначала адаптировать контент и архив, затем убрать ненужные схемы |
| scripts/resident_event_facts.gd | Схема memories, set_collection, find и advance_all | Удалить проекцию и обслуживающий путь; прочие факты оставить |
| scripts/event_context_builder.gd | Общий путь requested_facts → snapshot_many | Проверить отсутствие запросов памяти; сам сборщик нужен другим событиям |
| scripts/day_event_processor.gd | Пока поддерживает memory.add в общем формате и транзакции | Отдельно удалить ветвь памяти и адаптировать изолированные тестовые определения; сейчас алгоритм не менялся |
| scripts/game_event_service.gd | _sync_residents привязывает data.memories к часам | Удалить привязку после удаления памяти |
| scripts/resident_runtime.gd | setup: bind_clock; _on_minute: memories.advance перед moodlets.advance | Удалить только память, сохранив порядок мудлетов, потребностей и режиссёра |
| scripts/resident_card.gd | Подписка memories.changed, _refresh_diary, DiaryToggle и очистка подписок | Удалить дневниковую часть и её подключения, сохранив карточку/навыки/мудлеты |
| scenes/ui/resident_details.tscn | Кнопка DiaryToggle и Label Diary | Удалить элементы и исправить обращения к ним |
| scripts/ui/info_panel.gd | _minute вызывает _refresh_diary при смене даты | Удалить только обновление дневника |
| tests/test_unified_diary.gd и memory-части test_event_effects.gd, test_day_event_processor.gd и контентных тестов | Память/версии/усиление/дневниковый UI; рядом есть проверки общих транзакций | Удалить устаревшие ожидания памяти, сохранить проверки прочих эффектов и атомарности |

Отдельного действующего класса Diary нет: личный дневник — отображение MemoryStore.
UI сейчас показывает все сохранившиеся записи, новейшие первыми. Название кнопки
«Дневник за текущий день» не означает отдельное хранилище дневных записей.

## Ночное обслуживание

MemoryStore._night_at задаёт границу 23:00. ResidentRuntime._on_minute обращается
к advance каждую игровую минуту; до ближайшей ночи есть дешёвый ранний выход.
На границе выполняются смысловое объединение записей, ослабление обычных на 5,
удаление нулевых обычных записей и ограничение min(10 + абсолютный игровой день, 50). permanent
защищает от автоматического ослабления/удаления и может оставить превышение лимита.
Скачки через несколько ночей обрабатываются существующим циклом.
ResidentEventFacts.snapshot_many также может обслужить память участников через
advance_all перед созданием фактов. Для полного удаления нужны оба пути, а не
только отключение ночного вызова у жителя. Сейчас оба пути сохранены.

## Что нельзя удалить вместе с дневником

Чат SocialFeed и общая летопись SettlementChronicle независимы. Дневник лишь
заимствует у SettlementChronicle функции даты/времени; класс летописи и её окно
нужно оставить. Общие EventStoreData, EventFacts, EventFactCollection, рендер
текстов и транзакционные примитивы используются другими данными. MAX_COLLECTION=256
в EventFacts — общий лимит, не специальное ограничение памяти; удалять его целиком
или убирать общие коллекции ради дневника нельзя.

## Рекомендуемый порядок следующих этапов

1. Адаптировать 22 старых определения с memory.add и архивные читатели памяти, сохранив согласованные прочие последствия.
2. Удалить memory-ветви старого/нового исполнителей, схемы и проекции, адаптировать общие транзакционные тесты.
3. Убрать DiaryToggle/Diary и подписки карточки/InfoPanel.
4. Удалить поле ResidentData.memories, обе привязки/обслуживание и сам MemoryStore с документацией и профильными тестами.

Ни один из этих следующих шагов здесь не выполнен. Новая система хранения,
замены памяти эффектами или автоматического переноса записей в state не добавлены.
