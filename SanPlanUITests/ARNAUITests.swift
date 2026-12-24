import XCTest

/// End-to-end UI tests for ARNA. The debug launch flags read in RootView.swift skip sign-in
/// (`--screenshot-signed-in`), pick the first tab (`--screenshot-tab N`) and seed a workout
/// (`--screenshot-active-workout <phase>`). They work in Debug builds only.
///
/// Data on the simulator survives between tests (money records, the workout program),
/// so every test accepts both a fresh install and the state an earlier test left behind.
final class ARNAUITests: XCTestCase {

    private var app: XCUIApplication!

    private enum Labels {
        static let moneyComposer = "Новая операция"
        static let plansComposer = "Что запланировать?"
        static let hideKeyboard = "Скрыть клавиатуру"
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - 1. Login

    @MainActor
    func test01_LoginScreenAppearsWithoutSignedInFixture() {
        launch(signedIn: false)

        // AuthService.loadStatus asks the server first; with no session cookie it ends signed out.
        let google = button("Войти через Google")
        XCTAssertTrue(google.waitForExistence(timeout: 30), "Login screen did not appear")
        XCTAssertTrue(text("A-san").exists, "A-san wordmark missing on the login screen")
        XCTAssertFalse(app.tabBars.firstMatch.exists, "Tabs must not show before sign-in")

        let owner = exactButton("Вход для владельца")
        XCTAssertTrue(owner.waitForExistence(timeout: 5))
        owner.tap()

        let password = app.secureTextFields.matching(NSPredicate(format: "label == %@ OR placeholderValue == %@", "Пароль владельца", "Пароль владельца")).firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 5), "Owner password field missing")
        let passwordLogin = button("Войти по паролю")
        XCTAssertTrue(passwordLogin.waitForExistence(timeout: 5))
        XCTAssertFalse(passwordLogin.isEnabled, "Password sign-in must stay disabled while the field is empty")
    }

    // MARK: - 2. Tabs

    @MainActor
    func test02_EveryTabOpensFromTheTabBar() {
        launch()

        XCTAssertTrue(text("Сегодня").waitForExistence(timeout: 10), "Today heading missing")
        assertTodayVisible()

        openTab("Деньги")
        assertMoneyVisible()

        openTab("Планы")
        assertPlansVisible()

        openTab("Тренировка")
        assertWorkoutVisible()

        openTab("Заметки")
        XCTAssertTrue(button("Купить домой").waitForExistence(timeout: 5) || text("Купить домой").waitForExistence(timeout: 1), "Seeded note missing")

        openTab("Сегодня")
        assertTodayVisible()
    }

    // MARK: - 3. Money: both file importers present the system picker

    @MainActor
    func test03_MoneyStatementAndVaultImportersPresentDocumentPicker() {
        launch(tab: 1)
        assertMoneyVisible()
        XCTAssertFalse(isDocumentPickerVisible(), "A document picker is already showing before any tap")
        openMoneySection("Операции")

        let statement = app.buttons["statement-import"]
        scrollTo(statement)
        statement.tap()
        XCTAssertTrue(waitUntil(15) { self.isDocumentPickerVisible() },
                      "«Импорт выписки» did not present the document picker")
        dismissDocumentPicker()

        let restore = exactButton("Восстановить из копии")
        scrollTo(restore)
        restore.tap()
        XCTAssertTrue(waitUntil(15) { self.isDocumentPickerVisible() },
                      "«Восстановить из копии» did not present the document picker")
        dismissDocumentPicker()

        // The statement importer still works after the vault one was used.
        scrollTo(statement)
        statement.tap()
        XCTAssertTrue(waitUntil(15) { self.isDocumentPickerVisible() },
                      "«Импорт выписки» stopped presenting the picker after a vault restore attempt")
        dismissDocumentPicker()
    }

    // MARK: - 4. Money: typed expense is saved

    @MainActor
    func test04_MoneyTypedExpenseIsSavedAndSurvivesTabSwitch() {
        launch(tab: 1)
        assertMoneyVisible()
        let token = uniqueToken()

        let field = openComposer(Labels.moneyComposer)
        typeInto(field, "потратил 2500 на обед \(token)")
        XCTAssertTrue(waitUntil(5) { self.value(of: field).contains(token) },
                      "Typed text did not reach the money field; value: \(value(of: field))")
        hideKeyboardIfNeeded()

        // «Добавить» in the bottom bar reads the phrase into drafts.
        let parse = app.buttons["money-add"]
        XCTAssertTrue(parse.waitForExistence(timeout: 5), "Money «Добавить» button missing")
        parse.tap()

        // Parsing may wait for the server before falling back to the phone's own rules.
        XCTAssertTrue(text("Проверь перед добавлением").waitForExistence(timeout: 15), "Review section did not appear after parsing")
        let confirm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Подтвердить и добавить")).firstMatch
        scrollTo(confirm)
        XCTAssertTrue(confirm.isEnabled, "Confirm is disabled: the parsed draft still has open questions")
        confirm.tap()

        let added = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Добавлено.")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 10), "No success message after confirming")
        // Confirming opens «Операции» with the record in today's block.
        XCTAssertTrue(recordRow(token).waitForExistence(timeout: 5), "The new expense is not on «Операции»")
        openMoneySection("Операции")
        expandOperationsFeed()
        let record = recordRow(token)
        XCTAssertTrue(record.waitForExistence(timeout: 5), "Saved expense is not in the operations feed")
        scrollTo(record)

        openTab("Планы")
        assertPlansVisible()
        openTab("Деньги")
        XCTAssertTrue(recordRow(token).waitForExistence(timeout: 5),
                      "Saved expense disappeared after switching tabs (the Операции tab must stay)")
    }

    // MARK: - 5. Money: draft survives a tab switch

    @MainActor
    func test05_MoneyDraftSurvivesTabSwitch() {
        launch(tab: 1)
        assertMoneyVisible()
        let token = uniqueToken()

        let field = openComposer(Labels.moneyComposer)
        typeInto(field, "черновик \(token)")
        XCTAssertTrue(waitUntil(5) { self.value(of: field).contains(token) }, "Typed text did not reach the money field")
        hideKeyboardIfNeeded()

        openTab("Сегодня")
        assertTodayVisible()
        openTab("Деньги")

        let again = openComposer(Labels.moneyComposer)
        XCTAssertTrue(waitUntil(5) { self.value(of: again).contains(token) },
                      "Money draft was lost after switching tabs; value: \(value(of: again))")
    }

    // MARK: - 6. Plans: draft survives a tab switch

    @MainActor
    func test06_PlansDraftSurvivesTabSwitch() {
        launch(tab: 2)
        assertPlansVisible()
        let token = uniqueToken()

        let field = openComposer(Labels.plansComposer)
        typeInto(field, "встреча \(token)")
        XCTAssertTrue(waitUntil(5) { self.value(of: field).contains(token) }, "Typed text did not reach the plans field")
        hideKeyboardIfNeeded()

        openTab("Тренировка")
        assertWorkoutVisible()
        openTab("Планы")

        let again = composerField(Labels.plansComposer)
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(5) { self.value(of: again).contains(token) },
                      "Plans draft was lost after switching tabs; value: \(value(of: again))")
    }

    // MARK: - 7. Workout

    @MainActor
    func test07_WorkoutRunFromProgramWithRestTimer() {
        launch(tab: 3)
        assertWorkoutVisible()
        endLeftoverWorkoutIfNeeded()

        // Build a one-exercise program when there is none yet.
        let start = button("Начать тренировку")
        if !start.waitForExistence(timeout: 2) {
            let add = button("Добавить упражнение")
            scrollTo(add)
            add.tap()
            let exercise = exactButton("Жим штанги лёжа")
            XCTAssertTrue(exercise.waitForExistence(timeout: 5), "Exercise library did not open")
            exercise.tap()
            let done = button("Готово")
            scrollTo(done)
            done.tap()
        }
        scrollTo(start)
        start.tap()

        // Preparing counts down by itself; skip it when it is still showing.
        let startNow = button("Начать сейчас")
        if startNow.waitForExistence(timeout: 3), startNow.isHittable {
            startNow.tap()
        }
        XCTAssertTrue(text("Рабочий подход").waitForExistence(timeout: 15), "Working set did not start")
        // Nothing is ticked yet, so the finish button on top closes without saving.
        XCTAssertEqual(workoutFinishButton().label, "Закрыть без сохранения", "Top finish button should close without saving before any set")

        let startRest = button("Подход сделан, отдых")
        if !startRest.waitForExistence(timeout: 3) {
            // A one-set exercise has no rest; add a set so one follows.
            let addSet = button("Добавить подход")
            scrollTo(addSet)
            addSet.tap()
            scrollTo(startRest)
        }
        XCTAssertTrue(startRest.waitForExistence(timeout: 5), "«Подход сделан, отдых» missing during a working set")
        startRest.tap()
        // AlarmKit asks on the first rest, sometimes several seconds late on CI; answer it whenever it comes.
        let restLabel = text("Отдых")
        let restStarted = waitUntil(20) {
            self.dismissSystemAlertIfPresent(timeout: 0.5)
            return restLabel.exists
        }
        XCTAssertTrue(restStarted, "Rest phase did not start")
        // The late alert must be gone before the timer is read: over a «+60 s» tap it sends the tap elsewhere.
        dismissSystemAlertIfPresent(timeout: 8)
        XCTAssertTrue(button("Пропустить отдых").exists, "Skip rest control missing")
        XCTAssertTrue(exactButton("Пауза").exists, "Pause control missing")
        XCTAssertTrue(exactButton("Добавить 15 секунд").exists, "+15 s control missing")
        XCTAssertTrue(exactButton("Убрать 15 секунд").exists, "−15 s control missing")
        let plus60 = exactButton("Добавить 60 секунд")
        XCTAssertTrue(plus60.exists, "+60 s control missing")

        scrollTo(plus60)
        let before = restSeconds()
        XCTAssertNotNil(before, "Rest timer (mm:ss) not found")
        plus60.tap()
        if let before {
            XCTAssertTrue(waitUntil(5) { (self.restSeconds() ?? 0) >= before + 45 },
                          "Rest timer did not grow after +60 s (was \(before), now \(restSeconds() ?? -1))")
        }

        exactButton("Пауза").tap()
        XCTAssertTrue(text("Отдых на паузе").waitForExistence(timeout: 5), "Pause did not take effect")
        XCTAssertTrue(exactButton("Пропустить отдых").exists, "Skip control missing while paused")
        let resume = button("Продолжить")
        XCTAssertTrue(resume.exists)
        resume.tap()
        XCTAssertTrue(text("Отдых").waitForExistence(timeout: 5), "Rest did not resume")

        button("Пропустить отдых").tap()
        XCTAssertTrue(text("Рабочий подход").waitForExistence(timeout: 5), "Skipping rest did not start the next set")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Подход 2 из")).firstMatch.exists,
                      "Set counter did not move to set 2")

        finishWorkoutEarly()
        XCTAssertTrue(text("Тренировка завершена").waitForExistence(timeout: 5), "Summary did not appear after finishing")
        // The first set was ticked by «Подход сделан, отдых», so the workout is kept and the summary closes with «Готово».
        let close = exactButton("Готово")
        scrollTo(close)
        close.tap()
        XCTAssertTrue(button("Начать тренировку").waitForExistence(timeout: 5), "Program overview did not return")
    }

    @MainActor
    func test08_SeededActiveWorkoutShowsControls() {
        launch(tab: 3, activeWorkout: "working")

        XCTAssertTrue(text("Рабочий подход").waitForExistence(timeout: 10), "Seeded working phase not shown")
        // Round 6: the name may sit inside a combined card label, so look for it in any element.
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Жим лёжа")).firstMatch.waitForExistence(timeout: 5),
                      "Seeded exercise name missing")
        XCTAssertTrue(text("Подход 1 из 4").exists, "Set counter missing")
        XCTAssertTrue(app.staticTexts["workout.clock"].exists, "Set stopwatch missing")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "В прошлый раз")).firstMatch.exists,
                      "«В прошлый раз» missing")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Добавить подход")).firstMatch.exists, "Add-set control missing")
        XCTAssertTrue(button("Подход сделан, отдых").exists, "«Подход сделан, отдых» missing")

        // Nothing ticked: the top button closes without saving. Tick the set by starting the rest, then it finishes with a question.
        XCTAssertEqual(workoutFinishButton().label, "Закрыть без сохранения", "Top finish button should close without saving before any set")
        button("Подход сделан, отдых").tap()
        dismissSystemAlertIfPresent(timeout: 5) // AlarmKit asks on the first rest.
        XCTAssertTrue(text("Отдых").waitForExistence(timeout: 5), "Rest phase did not start")

        // The finish dialog opens and can be cancelled without changing the workout.
        let finish = workoutFinishButton()
        XCTAssertTrue(waitUntil(5) { finish.label == "Завершить" }, "Top finish button did not switch to «Завершить» after a set")
        finish.tap()
        let confirm = exactButton("Завершить и сохранить")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Finish confirmation did not appear")
        // iOS 26 shows the dialog as a popover without the cancel button; a tap outside cancels it.
        let keepGoing = exactButton("Продолжить тренировку")
        let dismissRegion = app.otherElements["PopoverDismissRegion"]
        if keepGoing.exists {
            keepGoing.tap()
        } else if dismissRegion.exists {
            dismissRegion.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()
        }
        XCTAssertTrue(waitUntil(5) { !self.exactButton("Завершить и сохранить").exists }, "The finish dialog did not close")
        XCTAssertTrue(text("Отдых").exists, "Cancelling the dialog changed the workout")
    }

    // MARK: - 8. Settings

    @MainActor
    func test09_SettingsOpenAndShowWorkoutDefaults() {
        launch(tab: 0)
        assertTodayVisible()

        let gear = exactButton("Профиль и настройки")
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()

        // Round 6: the profile lists settings by section; «Тренировка» holds the workout defaults.
        XCTAssertTrue(text("Электронная почта").waitForExistence(timeout: 10), "Profile sheet did not open")
        let workoutSettings = app.buttons["profile-settings-workout"]
        scrollTo(workoutSettings)
        workoutSettings.tap()

        let restBetweenExercises = text("Отдых между упражнениями")
        scrollTo(restBetweenExercises)
        XCTAssertTrue(text("Подходов").exists, "Default sets row missing")
        XCTAssertTrue(text("Отдых между подходами").exists, "Default rest row missing")
        XCTAssertTrue(exactButton("Больше: Подходов").exists)
        XCTAssertTrue(exactButton("Меньше: Подходов").exists)
        XCTAssertTrue(text("Применяется к новым упражнениям. Уже добавленные не меняются.").exists)

        let back = exactButton("Назад")
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        // The profile root stays in the hierarchy under a pushed page; wait for the pop to finish before closing.
        XCTAssertTrue(waitUntil(5) { !restBetweenExercises.exists }, "Workout settings did not close")

        let close = exactButton("Закрыть профиль")
        // The round-6 profile header scrolls with the list, so bring it back before closing.
        scrollTo(close)
        XCTAssertTrue(waitUntil(5) { close.isHittable }, "Profile close button not reachable")
        close.tap()
        XCTAssertTrue(waitUntil(5) { !self.text("Электронная почта").exists }, "Profile sheet did not close")
    }

    /// The profile closes from its header right after opening (the arc card's stripes once swallowed this tap).
    @MainActor
    func test11_ProfileClosesFromHeader() {
        launch(tab: 0)
        assertTodayVisible()
        let gear = exactButton("Профиль и настройки")
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()
        XCTAssertTrue(text("Электронная почта").waitForExistence(timeout: 10), "Profile sheet did not open")
        let close = exactButton("Закрыть профиль")
        XCTAssertTrue(waitUntil(5) { close.isHittable }, "Profile close button not reachable")
        close.tap()
        XCTAssertTrue(waitUntil(5) { !self.text("Электронная почта").exists }, "Profile sheet did not close from the header")
    }

    // MARK: - 10. Notes and the shared «+»

    @MainActor
    func test10_PlusSavesNoteAndHandsTextToPlans() {
        launch(tab: 0)
        assertTodayVisible()
        let token = uniqueToken()

        let plus = exactButton("Записать")
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "«+» missing on Today")
        plus.tap()
        let field = composerField("Мысль, список, план или трата")
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Composer did not open")
        typeInto(field, "заметка \(token)")
        let save = exactButton("Сохранить заметку")
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(waitUntil(5) { !field.exists }, "Composer did not close after saving")

        openTab("Заметки")
        XCTAssertTrue(waitUntil(5) { self.button("заметка \(token)").exists || self.text("заметка \(token)").exists }, "Saved note not in the list")

        // Make a plan: the text lands in the Plans field, nothing is parsed on its own.
        exactButton("Записать").tap()
        let again = composerField("Мысль, список, план или трата")
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        typeInto(again, "созвон \(token) завтра в 10")
        // The text waits inside the closed window.
        exactButton("Закрыть").tap()
        XCTAssertTrue(waitUntil(5) { !again.exists }, "The window did not close")
        exactButton("Записать").tap()
        XCTAssertTrue(waitUntil(5) { again.exists && self.value(of: again).contains("созвон \(token)") }, "The text was lost with the window")
        hideKeyboardIfNeeded()
        let makePlan = button("Сделать планом")
        XCTAssertTrue(makePlan.waitForExistence(timeout: 5))
        makePlan.tap()
        assertPlansVisible()
        let plans = composerField(Labels.plansComposer)
        XCTAssertTrue(plans.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(5) { self.value(of: plans).contains("созвон \(token)") }, "Text did not reach the Plans field; value: \(value(of: plans))")
    }

    /// A pinch on the cards makes them small and back, and never opens a note under the fingers.
    @MainActor
    func test12_NotesPinchChangesColumns() {
        launch(tab: 4, extra: ["--screenshot-demo-data", "--screenshot-screen", "notes-list"])
        let view = app.buttons["notes-view"]
        XCTAssertTrue(view.waitForExistence(timeout: 10), "View button missing")
        XCTAssertTrue(waitUntil(5) { self.value(of: view).hasPrefix("Крупные") }, "value: \(value(of: view))")
        // On a card, not on the whole list: the list lies under the tab bar, and a finger that starts there is not the list's.
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'note-card-' AND label CONTAINS 'Список покупок'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Card missing")
        card.pinch(withScale: 0.4, velocity: -1)
        XCTAssertTrue(waitUntil(5) { self.value(of: view).hasPrefix("Мелкие") }, "Pinch did not make three columns: \(value(of: view))")
        XCTAssertTrue(view.isHittable, "The pinch opened a note")
        view.tap()
        XCTAssertTrue(waitUntil(5) { self.value(of: view).hasPrefix("Крупные") }, "The button did not bring two columns back")
    }

    /// The sheet of a tap on the mascot: a ready question gets an answer, «сколько…» is counted on the phone, «Да» starts the tour.
    @MainActor
    func test13_MascotAnswersAndExplainsTheScreen() {
        launch(tab: 1, extra: ["--screenshot-demo-data", "--screenshot-screen", "money-overview", "--screenshot-mascot", "base"])
        XCTAssertTrue(app.buttons["pet-help-yes"].waitForExistence(timeout: 15), "The sheet did not open")
        app.buttons["Как назвать счёт?"].tap()
        let answer = app.staticTexts["pet-answer"]
        XCTAssertTrue(answer.waitForExistence(timeout: 10), "No answer")
        XCTAssertTrue(answer.label.contains("Сводке"), answer.label)

        let field = app.textFields["pet-question"]
        field.tap()
        field.typeText("Сколько у меня денег")
        XCTAssertTrue(app.buttons["pet-send"].isHittable, "The keyboard covers the send button")
        app.buttons["pet-send"].tap()
        XCTAssertTrue(waitUntil(10) { answer.exists && answer.label.hasPrefix("Свободно") }, answer.exists ? answer.label : "No answer")

        app.buttons["pet-help-yes"].tap()
        XCTAssertTrue(app.buttons["tour-next"].waitForExistence(timeout: 10), "«Да» did not start the tour")
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "tour"
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// A long press on a saved plan offers «Удалить».
    @MainActor
    func test14_LongPressOffersToDeleteAPlan() {
        launch(tab: 2, extra: ["--screenshot-demo-data", "--screenshot-screen", "plans-plans"])
        let plan = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Созвон по проекту")).firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 15), "No demo plan")
        plan.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Удалить"].waitForExistence(timeout: 5), "The menu has no «Удалить»")
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "plan-menu"
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// A picture and a colour of one's own: found by a word, kept after «Готово», given back by «Сбросить».
    @MainActor
    func test15_OwnIconIsChosenAndReset() {
        launch(tab: 4, extra: ["--screenshot-demo-data", "--screenshot-screen", "notes-editor"])
        let pick = app.buttons["icon-pick"]
        XCTAssertTrue(pick.waitForExistence(timeout: 15), "No picture in the note")
        pick.tap()
        XCTAssertTrue(text("Подобрана по названию").waitForExistence(timeout: 5), "The window did not open")
        let search = app.textFields["icon-search"]
        search.tap()
        search.typeText("машин")
        let car = exactButton("Машина")
        XCTAssertTrue(car.waitForExistence(timeout: 5), "Nothing found by a word")
        car.tap()
        exactButton("Розовый").tap()
        app.buttons["icon-done"].tap()

        XCTAssertTrue(waitUntil(5) { !search.exists }, "«Готово» did not close the window")
        pick.tap()
        XCTAssertTrue(text("Выбрана вами").waitForExistence(timeout: 5), "The choice was not kept")
        exactButton("Сбросить").tap()
        XCTAssertTrue(text("Подобрана по названию").waitForExistence(timeout: 5))
    }

    /// The pin of a sticker takes it down, «Отменить» puts it back, and neither opens the note.
    @MainActor
    func test16_PinUnpinsANote() {
        launch(tab: 4, extra: ["--screenshot-demo-data", "--screenshot-screen", "notes-list"])
        let pins = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'note-unpin-'"))
        XCTAssertTrue(pins.firstMatch.waitForExistence(timeout: 15), "No pin on a sticker")
        let count = pins.count
        pins.firstMatch.tap()
        XCTAssertTrue(waitUntil(5) { pins.count == count - 1 }, "The pin did not take the note down")
        XCTAssertTrue(app.buttons["notes-view"].isHittable, "The pin opened the note")
        app.buttons["undo-button"].tap()
        XCTAssertTrue(waitUntil(5) { pins.count == count }, "«Отменить» did not put it back")
    }

    /// Pushed to the side, the mascot goes behind it and looks out from there; a tap brings it back.
    @MainActor
    func test17_MascotHidesBehindTheSideAndComesBack() {
        launch(tab: 0, extra: ["--screenshot-demo-data"], pet: true)
        let pet = app.descendants(matching: .any)["pet"]
        XCTAssertTrue(pet.waitForExistence(timeout: 15), "No mascot")
        // It finds its place first.
        Thread.sleep(forTimeInterval: 4)
        pet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)))
        // The way behind the side, as the finger lets go.
        for step in 1...6 {
            let frame = XCTAttachment(screenshot: app.screenshot())
            frame.name = "pet-exit-\(step)"
            frame.lifetime = .keepAlways
            add(frame)
        }
        let call = app.buttons["pet-call"]
        XCTAssertTrue(call.waitForExistence(timeout: 5), "It did not hide")
        XCTAssertTrue(waitUntil(5) { call.frame.minX < self.app.frame.maxX - 20 }, "It does not look out: \(call.frame)")
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "pet-hidden"
        picture.lifetime = .keepAlways
        add(picture)
        call.tap()
        XCTAssertTrue(waitUntil(5) { !call.exists && pet.exists }, "The tap did not bring it back")
    }

    /// The first tap opens the window even when a finger has just slipped over the hero, waving and hopping to its place
    /// at that moment. What lies beside the hero takes its own taps.
    @MainActor
    func test19_MascotAnswersTheFirstTap() {
        launch(tab: 0, extra: ["--screenshot-demo-data"], pet: true)
        let pet = app.descendants(matching: .any)["pet"]
        XCTAssertTrue(pet.waitForExistence(timeout: 15), "No mascot")
        // Each move draws the hero anew and for that moment the element has no frame, so its place is read once per touch.
        func finger() -> XCUICoordinate {
            var frame = CGRect.null
            _ = waitUntil(2) { frame = pet.exists ? pet.frame : .null; return !frame.isEmpty && !frame.isInfinite }
            return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * 0.75))
        }
        // Short pulls with no pause between them fall on the starts and ends of its moves.
        for _ in 1...4 {
            let start = finger()
            start.press(forDuration: 0.01, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -24)))
        }
        XCTAssertTrue(waitUntil(5) { pet.exists }, "The hero went away")
        // It stands again, where it was put.
        Thread.sleep(forTimeInterval: 4)
        finger().tap()
        let no = app.buttons["pet-help-no"]
        XCTAssertTrue(no.waitForExistence(timeout: 5), "The first tap was lost")
        no.tap()
        XCTAssertTrue(waitUntil(5) { !no.exists && pet.exists }, "The window did not close")
        openTab("Планы")
        assertPlansVisible()
        exactButton("Профиль и настройки").tap()
        XCTAssertTrue(exactButton("Закрыть профиль").waitForExistence(timeout: 5), "The hero took a tap meant for the screen")
    }

    /// The day under the pencil: its exercises unfold, take another picture, join into one set, and one tap does the whole set.
    @MainActor
    func test20_TwoExercisesShareASet() {
        launch(tab: 3, extra: ["--screenshot-demo-data", "--screenshot-screen", "workout-plan"])
        func keep(_ name: String) {
            let picture = XCTAttachment(screenshot: app.screenshot())
            picture.name = name
            picture.lifetime = .keepAlways
            add(picture)
        }
        let unfold = exactButton("Показать упражнения")
        XCTAssertTrue(unfold.waitForExistence(timeout: 15), "No day card")
        unfold.tap()
        XCTAssertTrue(text("В одном подходе · 3 круга").waitForExistence(timeout: 5), "The shared set is not marked in the day")
        keep("training-day")

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Изменить: Грудь + трицепс'")).firstMatch.tap()
        let title = app.textFields["workout-day-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The pencil did not open the day")
        let join = app.buttons["workout-join-1"]
        XCTAssertTrue(join.label.hasPrefix("Делать в одном подходе"), "Two exercises stand apart at first: \(join.label)")
        join.tap()
        XCTAssertTrue(waitUntil(5) { join.label.hasPrefix("Разделить") }, "The exercises were not joined")
        exactButton("Отменить").tap()
        XCTAssertTrue(waitUntil(5) { join.label.hasPrefix("Делать в одном подходе") }, "«Отменить» did not part them")
        join.tap()
        XCTAssertTrue(waitUntil(5) { join.label.hasPrefix("Разделить") }, "The exercises were not joined again")
        keep("training-editor")

        app.buttons.matching(identifier: "icon-pick").firstMatch.tap()
        let search = app.textFields["icon-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), "The pictures did not open")
        keep("training-icons")
        app.buttons["icon-done"].tap()
        XCTAssertTrue(waitUntil(5) { !search.exists }, "«Готово» did not close the pictures")
        exactButton("Готово").tap()

        let start = exactButton("Начать тренировку")
        scrollTo(start)
        start.tap()
        let startNow = button("Начать сейчас")
        if startNow.waitForExistence(timeout: 3), startNow.isHittable { startNow.tap() }
        XCTAssertTrue(text("Рабочий подход").waitForExistence(timeout: 15), "Working set did not start")
        XCTAssertTrue(text("1. Жим лёжа").exists && text("2. Жим гантелей под углом").exists, "Both exercises should be on the screen")
        // «Отменить» of the start is still there: it covers neither the main button nor the weight and reps of either exercise.
        let moreReps = app.buttons.matching(NSPredicate(format: "label == 'Больше: Повторы'"))
        XCTAssertTrue(exactButton("Отменить").exists, "Nothing offers to take the start back")
        XCTAssertTrue(waitUntil(5) { moreReps.count > 1 && moreReps.element(boundBy: 1).isHittable }, "The second exercise is cut off")
        XCTAssertTrue(button("Подход сделан, отдых").isHittable, "The main button is covered")
        keep("training-shared-set")
        button("Подход сделан, отдых").tap()
        XCTAssertTrue(waitUntil(20) {
            self.dismissSystemAlertIfPresent(timeout: 0.5)
            return self.text("Отдых").exists
        }, "One tap should finish the whole set and start the rest")
        dismissSystemAlertIfPresent(timeout: 8)
        // The simulator has no leave for alarms: its warning goes away with one tap and leaves the room to the exercises.
        let warning = app.buttons["Закрыть уведомление об ошибке"]
        if warning.exists { warning.tap() }
        XCTAssertTrue(waitUntil(8) { !warning.exists && moreReps.element(boundBy: 1).isHittable }, "The second exercise is cut off during the rest")
        keep("training-shared-rest")
        button("Пропустить отдых").tap()
        XCTAssertTrue(text("1. Жим лёжа").waitForExistence(timeout: 5) && text("2. Жим гантелей под углом").exists, "The next round should hold both again")
        finishWorkoutEarly()
        XCTAssertTrue(text("Тренировка завершена").waitForExistence(timeout: 5), "Summary did not appear after finishing")
        let close = exactButton("Готово")
        scrollTo(close)
        close.tap()
    }

    /// The date on «Сегодня» opens the calendar: a missed habit gets its streak back, months turn, a line leads to its section.
    @MainActor
    func test21_CalendarBringsAStreakBack() {
        launch(tab: 0, extra: ["--screenshot-demo-data"])
        let date = app.buttons["open-calendar"]
        XCTAssertTrue(date.waitForExistence(timeout: 15), "The date is not a button")
        date.tap()

        let restore = exactButton("Вернуть серию: Вода")
        XCTAssertTrue(restore.waitForExistence(timeout: 10), "Yesterday's miss is not offered back")
        restore.tap()
        let cancel = exactButton("Отменить возврат серии: Вода")
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "The streak was not brought back")
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "calendar-restored"
        picture.lifetime = .keepAlways
        add(picture)
        cancel.tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 5), "A slip of the finger cannot be taken back")

        exactButton("Следующий месяц").tap()
        XCTAssertTrue(waitUntil(5) { !restore.exists }, "The day under another month did not change")
        exactButton("Предыдущий месяц").tap()

        let plans = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Планы, '")).firstMatch
        XCTAssertTrue(plans.waitForExistence(timeout: 5), "The day has no line of plans")
        plans.tap()
        XCTAssertTrue(waitUntil(5) { !cancel.exists && !restore.exists }, "The calendar stayed open")
        assertPlansVisible()
    }

    /// «План» leads to «Подписки и долги»: a debt is written down, closed with a tap and brought back.
    @MainActor
    func test22_DebtIsWrittenClosedAndBroughtBack() {
        launch(tab: 1, extra: ["--screenshot-demo-data", "--screenshot-screen", "money-plan"])
        let row = app.buttons["money-regular"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "No way to the subscriptions")
        row.tap()
        let add = app.buttons["money-add-debt"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "The screen did not open")
        for _ in 0..<4 where !add.isHittable { app.swipeUp() }
        add.tap()

        let person = app.textFields["money-debt-person"]
        XCTAssertTrue(person.waitForExistence(timeout: 5), "No field for the name")
        person.tap()
        person.typeText("Test")
        let amount = app.textFields["money-debt-amount"]
        amount.tap()
        amount.typeText("7000")
        app.buttons["money-debt-save"].tap()

        let close = exactButton("Закрыть долг: Test")
        XCTAssertTrue(close.waitForExistence(timeout: 5), "The debt was not written down")
        for _ in 0..<4 where !close.isHittable { app.swipeUp() }
        close.tap()
        XCTAssertTrue(waitUntil(5) { !close.exists }, "The debt was not closed")
        // The app's own bar lies under the sheet: only the one on top can be tapped.
        let undo = app.buttons.matching(identifier: "undo-button")
        XCTAssertTrue(waitUntil(5) { undo.allElementsBoundByIndex.contains { $0.isHittable } }, "Nothing to undo with")
        undo.allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5), "A slip of the finger cannot be taken back")
    }

    /// A request becomes a card; nothing is saved before «Создать», and «Отменить» takes it back.
    @MainActor
    func test18_MascotCardIsSavedAndUndone() {
        launch(tab: 2, extra: ["--screenshot-demo-data", "--screenshot-screen", "plans-habits", "--screenshot-mascot", "base"])
        let ask = app.buttons["Создай привычку читать"]
        XCTAssertTrue(ask.waitForExistence(timeout: 15), "The sheet did not open")
        // A tap while the sheet is still rising lands on the button below.
        var seen = CGRect.null
        XCTAssertTrue(waitUntil(5) { defer { seen = ask.frame }; return ask.frame == seen }, "The sheet never stood still")
        ask.tap()
        let save = app.buttons["pet-card-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "No card")
        XCTAssertFalse(app.staticTexts["pet-done"].exists, "Saved without a tap")
        save.tap()
        XCTAssertTrue(app.staticTexts["pet-done"].waitForExistence(timeout: 5), "«Создать» saved nothing")
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "mascot-saved"
        picture.lifetime = .keepAlways
        add(picture)
        app.buttons["pet-undo"].tap()
        XCTAssertTrue(waitUntil(5) { !self.app.staticTexts["pet-done"].exists }, "«Отменить» did not take it back")
    }

    // MARK: - Launch

    @MainActor
    private func launch(signedIn: Bool = true, tab: Int? = nil, activeWorkout: String? = nil, extra: [String] = [], pet: Bool = false) {
        let app = XCUIApplication()
        var arguments: [String] = []
        if signedIn { arguments.append("--screenshot-signed-in") }
        if !pet { arguments.append("--no-pet") }
        if let tab { arguments += ["--screenshot-tab", String(tab)] }
        if let activeWorkout { arguments += ["--screenshot-active-workout", activeWorkout] }
        app.launchArguments += arguments + extra

        addUIInterruptionMonitor(withDescription: "System permission alert") { alert in
            let deny = alert.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@ OR label BEGINSWITH[c] %@", "Don", "Не ")).firstMatch
            if deny.exists { deny.tap(); return true }
            if alert.buttons.count > 0 { alert.buttons.element(boundBy: 0).tap(); return true }
            return false
        }

        app.launch()
        self.app = app
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "App did not reach the foreground")
    }

    // MARK: - Screen checks

    @MainActor
    private func assertTodayVisible(file: StaticString = #filePath, line: UInt = #line) {
        let plansAction = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@ OR label BEGINSWITH %@", "Добавить план", "Все планы", "Запланировать")).firstMatch
        XCTAssertTrue(plansAction.waitForExistence(timeout: 10), "Today screen not shown", file: file, line: line)
        XCTAssertTrue(text("Сегодня").exists, "Today heading missing", file: file, line: line)
    }

    @MainActor
    private func assertMoneyVisible(file: StaticString = #filePath, line: UInt = #line) {
        let shown = waitUntil(10) {
            self.app.buttons["statement-import"].exists || self.app.buttons["can-spend-today"].exists
        }
        XCTAssertTrue(shown, "Money screen not shown (no statement import, no «Свободные деньги»)", file: file, line: line)
        XCTAssertTrue(text("Деньги").exists, "Money heading missing", file: file, line: line)
        XCTAssertTrue(app.buttons["shell-plus"].exists, "«+» next to the bar missing", file: file, line: line)
        if app.buttons["can-spend-today"].exists {
            for tab in ["Сводка", "Отложено", "План", "Операции"] {
                XCTAssertTrue(exactButton(tab).exists, "Money tab «\(tab)» missing", file: file, line: line)
            }
        }
    }

    @MainActor
    private func assertPlansVisible(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(exactButton("Будильники").waitForExistence(timeout: 10), "Plans screen not shown", file: file, line: line)
        XCTAssertTrue(exactButton("Профиль и настройки").exists, "Plans profile button missing", file: file, line: line)
        XCTAssertTrue(text("Планы").exists, "Plans heading missing", file: file, line: line)
    }

    @MainActor
    private func assertWorkoutVisible(file: StaticString = #filePath, line: UInt = #line) {
        let shown = waitUntil(10) {
            self.button("Добавить упражнение").exists
                || self.button("Изменить: ").exists
                || self.app.buttons["workout-finish"].exists
                || self.text("Тренировка завершена").exists
        }
        XCTAssertTrue(shown, "Workout screen not shown (no builder, program, active or finished workout)", file: file, line: line)
        XCTAssertTrue(text("Тренировка").exists, "Workout heading missing", file: file, line: line)
    }

    // MARK: - Element lookup

    @MainActor
    private func button(_ fragment: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    @MainActor
    private func exactButton(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    @MainActor
    private func text(_ label: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// ComposerField is a vertical-axis TextField; depending on the OS it surfaces as a text field or a text view.
    @MainActor
    private func composerField(_ label: String) -> XCUIElement {
        let types = [XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue].map { NSNumber(value: $0) }
        let predicate = NSPredicate(format: "elementType IN %@ AND (label == %@ OR placeholderValue == %@)", types, label, label)
        return app.descendants(matching: .any).matching(predicate).firstMatch
    }

    @MainActor
    private func recordRow(_ token: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", token)).firstMatch
    }

    @MainActor
    private func value(of element: XCUIElement) -> String {
        (element.value as? String) ?? ""
    }

    /// Cyrillic letters only: no digits (the money parser rejects a second number), no autocorrect target
    /// in an English keyboard, and none of the parser's keywords can form from this alphabet.
    private func uniqueToken() -> String {
        let alphabet = Array("абвгдежзик")
        let stamp = Int(Date().timeIntervalSince1970 * 1000) % 1_000_000
        let digits = String(format: "%06ld", stamp)
        return String(digits.compactMap { $0.wholeNumberValue.map { alphabet[$0] } })
    }

    // MARK: - Interaction helpers

    private func tabIndex(_ title: String) -> Int {
        ["Сегодня": 0, "Деньги": 1, "Планы": 2, "Тренировка": 3, "Заметки": 4][title] ?? -1
    }

    @MainActor
    private func openTab(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        hideKeyboardIfNeeded()
        let tab = app.buttons["tab-\(tabIndex(title))"]
        if tab.waitForExistence(timeout: 5) {
            tab.tap()
        } else {
            let fallback = exactButton(title)
            XCTAssertTrue(fallback.waitForExistence(timeout: 5), "Tab «\(title)» not found", file: file, line: line)
            fallback.tap()
        }
    }

    /// Picks a tab inside the Money screen; an empty money screen has no tabs and shows everything at once.
    @MainActor
    private func openMoneySection(_ title: String) {
        hideKeyboardIfNeeded()
        let segment = exactButton(title)
        if segment.waitForExistence(timeout: 3) { segment.tap() }
    }

    /// The magnifier opens the search and the filters above the feed.
    @MainActor
    private func expandOperationsFeed(file: StaticString = #filePath, line: UInt = #line) {
        let search = app.textFields["operations-search"]
        if !search.exists {
            let header = app.buttons["operations-filters"]
            scrollTo(header, file: file, line: line)
            header.tap()
        }
        XCTAssertTrue(search.waitForExistence(timeout: 5),
                      "Operations feed is not shown", file: file, line: line)
    }

    /// «+» opens the section's own field; a field with an unfinished phrase is already on screen.
    @MainActor
    private func openComposer(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let field = composerField(label)
        if !field.waitForExistence(timeout: 2) { app.buttons["shell-plus"].tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Field «\(label)» did not open", file: file, line: line)
        return field
    }

    @MainActor
    private func hideKeyboardIfNeeded() {
        // The keyboard bar's «Готово» (in the section's colour).
        let bar = app.buttons["kbd-done"]
        if bar.exists && bar.isHittable {
            bar.tap()
        } else if app.keyboards.firstMatch.exists {
            // Screens dismiss the keyboard when the content is dragged down.
            drag(from: 0.30, to: 0.60)
        }
        _ = waitUntil(3) { !self.app.keyboards.firstMatch.exists }
    }

    /// Scrolls with slow drags until the element is fully on screen, above the tab bar and keyboard.
    @MainActor
    private func scrollTo(_ element: XCUIElement, maxDrags: Int = 14, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Element not found: \(element)", file: file, line: line)
        var drags = 0
        while !isOnScreen(element) && drags < maxDrags {
            if element.frame.minY < visibleTop() {
                // Below a pinned header (Money keeps balance, «Можно потратить сегодня» and tabs on top, ~40% of the screen).
                drag(from: 0.50, to: 0.80)
            } else {
                drag(from: 0.80, to: 0.50)
            }
            drags += 1
        }
        XCTAssertTrue(isOnScreen(element), "Could not scroll to element: \(element)", file: file, line: line)
    }

    @MainActor
    private func drag(from startY: CGFloat, to endY: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: endY))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    @MainActor
    private func visibleTop() -> CGFloat {
        app.windows.firstMatch.frame.minY + 50
    }

    @MainActor
    private func isOnScreen(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        guard !frame.isEmpty else { return false }
        var bottom = app.windows.firstMatch.frame.maxY
        let tabBar = app.otherElements["arna-tab-bar"]
        if tabBar.exists, !tabBar.frame.isEmpty { bottom = min(bottom, tabBar.frame.minY) }
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, !keyboard.frame.isEmpty { bottom = min(bottom, keyboard.frame.minY) }
        guard frame.minY >= visibleTop(), frame.maxY <= bottom - 2 else { return false }
        if element.elementType == .button || element.elementType == .textField || element.elementType == .textView {
            return element.isHittable
        }
        return true
    }

    @MainActor
    @discardableResult
    /// Taps a field until it holds the keyboard, then types; on a slow simulator the first tap can land before focus.
    private func typeInto(_ field: XCUIElement, _ text: String) {
        for _ in 0..<3 {
            field.tap()
            if waitUntil(3, { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true }) { break }
        }
        field.typeText(text)
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return condition()
    }

    // MARK: - Document picker

    @MainActor
    private func isDocumentPickerVisible() -> Bool {
        let candidates: [XCUIElement] = [
            app.buttons["Cancel"],
            app.navigationBars["Recents"],
            app.navigationBars["Browse"],
            app.buttons["Recents"],
            app.buttons["Browse"],
            app.staticTexts["Recents"],
            app.staticTexts["Browse"]
        ]
        return candidates.contains { $0.exists }
    }

    @MainActor
    private func dismissDocumentPicker(file: StaticString = #filePath, line: UInt = #line) {
        let cancel = app.buttons["Cancel"]
        let close = app.buttons["Close"]
        if cancel.exists {
            cancel.tap()
        } else if close.exists {
            close.tap()
        } else {
            drag(from: 0.12, to: 0.95)
        }
        XCTAssertTrue(waitUntil(10) { !self.isDocumentPickerVisible() }, "Document picker did not close", file: file, line: line)
        XCTAssertTrue(app.buttons["statement-import"].waitForExistence(timeout: 5), "Money screen not back after the picker", file: file, line: line)
    }

    // MARK: - Workout helpers

    @MainActor
    private func restSeconds() -> Int? {
        let timer = app.staticTexts["workout.clock"]
        guard timer.waitForExistence(timeout: 3) else { return nil }
        let parts = timer.label.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return parts[0] * 60 + parts[1]
    }

    @MainActor
    private func finishWorkoutEarly() {
        let finish = workoutFinishButton()
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        XCTAssertEqual(finish.label, "Завершить", "A ticked set should make the top button «Завершить»")
        finish.tap()
        let confirm = exactButton("Завершить и сохранить")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Finish confirmation did not appear")
        confirm.tap()
    }

    /// «Завершить» on top of a running workout; «Закрыть без сохранения» until a set is ticked.
    @MainActor
    private func workoutFinishButton() -> XCUIElement {
        app.buttons["workout-finish"]
    }

    /// A workout left running by an earlier failed test would hide the program; end it first.
    @MainActor
    private func endLeftoverWorkoutIfNeeded() {
        let finish = workoutFinishButton()
        if finish.exists {
            if finish.label == "Закрыть без сохранения" {
                finish.tap()
                return
            }
            finishWorkoutEarly()
        }
        // A finished summary closes with «Готово», or «Закрыть без сохранения» when nothing was ticked.
        if text("Тренировка завершена").waitForExistence(timeout: 2) {
            let close = exactButton("Готово").exists ? exactButton("Готово") : exactButton("Закрыть без сохранения")
            scrollTo(close)
            close.tap()
        }
    }

    /// System alerts (AlarmKit permission) belong to SpringBoard; answer «Don't Allow» so no real alarm rings later.
    @MainActor
    private func dismissSystemAlertIfPresent(timeout: TimeInterval) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: timeout) else { return }
        let deny = alert.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@ OR label BEGINSWITH[c] %@", "Don", "Не ")).firstMatch
        if deny.exists {
            deny.tap()
        } else if alert.buttons.count > 0 {
            alert.buttons.element(boundBy: 0).tap()
        }
        _ = waitUntil(5) { !alert.exists }
    }
}
