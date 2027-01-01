defmodule SorteiosWeb.RoomLiveTest do
  use SorteiosWeb.ConnCase

  import Phoenix.LiveViewTest
  import Sorteios.RoomsFixtures

  alias Sorteios.Rooms

  # ---------------------------------------------------------------------------
  # Session helpers
  # ---------------------------------------------------------------------------

  defp conn_as_admin(conn, room) do
    init_test_session(conn, %{
      "name" => "Admin User",
      "email" => "admin@example.com",
      "admin:#{room.id}" => room.id
    })
  end

  defp conn_as_user(conn) do
    init_test_session(conn, %{
      "name" => "Regular User",
      "email" => "user@example.com"
    })
  end

  # ---------------------------------------------------------------------------
  # Access control
  # ---------------------------------------------------------------------------

  describe "Show - access control" do
    setup do
      %{room: room_fixture()}
    end

    test "redirects when session is missing", %{conn: conn, room: room} do
      assert {:error, {:redirect, %{to: path}}} =
               live(conn, Routes.room_show_path(conn, :show, room))

      assert path =~ "/"
      assert path =~ room.id
    end

    test "displays room id when session is present", %{conn: conn, room: room} do
      conn = conn_as_user(conn)
      {:ok, _lv, html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert html =~ room.id
    end

    test "shows the current user in the participants list", %{conn: conn, room: room} do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert render(lv) =~ "Regular User"
    end

    test "admin user is shown in the participants list", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert render(lv) =~ "Admin User"
    end

    test "participants cannot change prizes", %{conn: conn, room: room} do
      prize = prize_fixture(room)
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      for {event, params} <- [
            {"quick_add_prize", %{}},
            {"create_prize", %{"prize" => %{"name" => "Cup", "quantity" => "1"}}},
            {"clone_prize", %{"prize-id" => prize.id}},
            {"start_edit_prize", %{"prize-id" => prize.id}},
            {"save_prize_name", %{"prize-id" => prize.id, "value" => "Cup"}},
            {"cancel_edit_prize", %{}},
            {"remove_prize", %{"prize-name" => prize.name}}
          ] do
        assert render_click(lv, event, params) =~ "Access denied"
        assert Rooms.list_prizes(room.id) == [prize]
      end
    end

    test "admin rights apply only to the current room", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room_fixture())
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      assert render_click(lv, "quick_add_prize") =~ "Access denied"
      assert Rooms.list_prizes(room.id) == []
    end

    test "missing or non-boolean admin status denies access" do
      for assigns <- [%{}, %{admin?: nil}, %{admin?: "true"}] do
        socket = %Phoenix.LiveView.Socket{
          assigns: Map.merge(%{__changed__: %{}, flash: %{}}, assigns)
        }

        assert {:noreply, result} =
                 SorteiosWeb.RoomLive.Show.handle_event("cancel_edit_prize", %{}, socket)

        assert Phoenix.Flash.get(result.assigns.flash, :error) == "Access denied"
        refute Map.has_key?(result.assigns, :editing_prize_id)
      end
    end

    test "participants can follow a draw while only the room admin can manage it", %{
      conn: conn,
      room: room
    } do
      prize = prize_fixture(room)
      path = Routes.room_show_path(conn, :show, room)
      {:ok, user, _html} = live(conn_as_user(conn), path)
      {:ok, admin, _html} = live(conn_as_admin(conn, room), path)

      admin |> element("button[phx-click='draw_prize']") |> render_click()
      send(admin.pid, {:run_search, prize.id})
      assert has_element?(admin, "button[phx-click='confirm_prize_winner']")
      reserved = Rooms.get_active_reservation(room.id)
      assert reserved.reserved_winner_email == "user@example.com"

      for event <- ["draw_prize", "confirm_prize_winner", "cancel_draw"] do
        html = render_click(user, event, %{"prize-id" => prize.id})
        assert html =~ "Access denied"
        assert html =~ "Waiting for the admin"
        assert Rooms.get_prize!(prize.id) == reserved
      end

      admin |> element("button[phx-click='confirm_prize_winner']") |> render_click()
      assert Rooms.get_prize!(prize.id).winner_email == "user@example.com"
      refute render(user) =~ "Waiting for the admin"
    end
  end

  # ---------------------------------------------------------------------------
  # Empty state
  # ---------------------------------------------------------------------------

  describe "Show - empty state (no prizes)" do
    setup do
      %{room: room_fixture()}
    end

    test "non-admin sees the empty-state waiting message", %{conn: conn, room: room} do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert render(lv) =~ "Waiting for prizes to be added…"
    end

    test "non-admin does not see an Add prize button", %{conn: conn, room: room} do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      refute has_element?(lv, "button[phx-click='quick_add_prize']")
    end

    test "admin sees Add prize button instead of the waiting message", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert has_element?(lv, "button[phx-click='quick_add_prize']")
    end

    test "admin does not see the waiting message", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      refute render(lv) =~ "Waiting for prizes to be added…"
    end
  end

  # ---------------------------------------------------------------------------
  # quick_add_prize — ordinal naming
  # ---------------------------------------------------------------------------

  describe "Show - quick_add_prize" do
    setup do
      %{room: room_fixture()}
    end

    test "first click creates '1st Prize'", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv |> element("button[phx-click='quick_add_prize']") |> render_click()

      assert render(lv) =~ "1st Prize"
    end

    test "second click creates '2nd Prize'", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv |> element("button[phx-click='quick_add_prize']") |> render_click()
      lv |> element("button[phx-click='quick_add_prize']") |> render_click()

      assert render(lv) =~ "2nd Prize"
    end

    test "third click creates '3rd Prize'", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv |> element("button[phx-click='quick_add_prize']") |> render_click()
      lv |> element("button[phx-click='quick_add_prize']") |> render_click()
      lv |> element("button[phx-click='quick_add_prize']") |> render_click()

      assert render(lv) =~ "3rd Prize"
    end

    test "fourth click creates '4th Prize'", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      for _ <- 1..4 do
        lv |> element("button[phx-click='quick_add_prize']") |> render_click()
      end

      assert render(lv) =~ "4th Prize"
    end

    test "all added prizes appear in the list", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      for _ <- 1..3 do
        lv |> element("button[phx-click='quick_add_prize']") |> render_click()
      end

      html = render(lv)
      assert html =~ "1st Prize"
      assert html =~ "2nd Prize"
      assert html =~ "3rd Prize"
    end

    test "adding a prize removes the empty-state waiting message", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv |> element("button[phx-click='quick_add_prize']") |> render_click()

      refute render(lv) =~ "Waiting for prizes to be added…"
    end

    test "the 'Add prize' list-header button appears once prizes exist", %{
      conn: conn,
      room: room
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv |> element("button[phx-click='quick_add_prize']") |> render_click()

      assert render(lv) =~ "Add prize"
    end
  end

  # ---------------------------------------------------------------------------
  # Prize list rendering
  # ---------------------------------------------------------------------------

  describe "Show - prize list rendering" do
    setup do
      room = room_fixture()
      prize = prize_fixture(room)
      %{room: room, prize: prize}
    end

    test "unclaimed prize name is shown", %{conn: conn, room: room, prize: prize} do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert render(lv) =~ prize.name
    end

    test "unclaimed prize is available to participants", %{conn: conn, room: room} do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert render(lv) =~ "Available"
    end

    test "claimed prize shows the winner's name", %{conn: conn, room: room} do
      prize_fixture(room, %{
        name: "Claimed Prize",
        winner_name: "Jane Doe",
        winner_email: "jane@example.com"
      })

      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert render(lv) =~ "Jane Doe"
    end

    test "non-admin does not see the winner's email", %{conn: conn, room: room} do
      prize_fixture(room, %{
        name: "Claimed Prize",
        winner_name: "Jane Doe",
        winner_email: "jane@example.com"
      })

      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      refute render(lv) =~ "jane@example.com"
    end

    test "admin sees the winner's email on a claimed prize", %{conn: conn, room: room} do
      prize_fixture(room, %{
        name: "Claimed Prize",
        winner_name: "Jane Doe",
        winner_email: "jane@example.com"
      })

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert render(lv) =~ "jane@example.com"
    end

    test "admin sees the delete button for an unclaimed prize", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert has_element?(lv, "button[phx-click='remove_prize']")
    end

    test "admin does not see the delete button for a claimed prize", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      {:ok, _} =
        Rooms.update_prize(prize, %{winner_name: "Jane Doe", winner_email: "jane@example.com"})

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      refute has_element?(lv, "button[phx-click='remove_prize']")
    end

    test "non-admin does not see the delete button", %{conn: conn, room: room} do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      refute has_element?(lv, "button[phx-click='remove_prize']")
    end
  end

  # ---------------------------------------------------------------------------
  # remove_prize
  # ---------------------------------------------------------------------------

  describe "Show - remove_prize" do
    setup do
      room = room_fixture()
      prize = prize_fixture(room)
      %{room: room, prize: prize}
    end

    test "admin can remove an unclaimed prize", %{conn: conn, room: room, prize: prize} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='remove_prize'][phx-value-prize-name='#{prize.name}']")
      |> render_click()

      refute render(lv) =~ prize.name
    end

    test "removing the last prize shows the admin empty-state button again", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='remove_prize'][phx-value-prize-name='#{prize.name}']")
      |> render_click()

      assert has_element?(lv, "button[phx-click='quick_add_prize']")
    end

    test "only the targeted prize is removed when multiple prizes exist", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      other = prize_fixture(room, %{name: "Other Prize"})

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='remove_prize'][phx-value-prize-name='#{prize.name}']")
      |> render_click()

      html = render(lv)
      refute html =~ prize.name
      assert html =~ other.name
    end

    test "removing a prize shows a success flash", %{conn: conn, room: room, prize: prize} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='remove_prize'][phx-value-prize-name='#{prize.name}']")
      |> render_click()

      assert render(lv) =~ "Prize removed successfully"
    end
  end

  # ---------------------------------------------------------------------------
  # Per-prize draw flow
  # ---------------------------------------------------------------------------

  describe "Show - draw_prize" do
    setup do
      room = room_fixture()
      prize = prize_fixture(room)
      # Add a second participant so there is someone eligible to draw
      {:ok, _} =
        Sorteios.Rooms.create_participant(%{
          name: "Other Person",
          email: "other@example.com",
          room_id: room.id
        })

      %{room: room, prize: prize}
    end

    test "admin sees a Draw button on each unclaimed prize", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert has_element?(lv, "button[phx-click='draw_prize']")
    end

    test "non-admin does not see a Draw button", %{conn: conn, room: room} do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      refute has_element?(lv, "button[phx-click='draw_prize']")
    end

    test "admin does not see a Draw button on a claimed prize", %{conn: conn, room: room} do
      claimed =
        prize_fixture(room, %{
          name: "Claimed",
          winner_name: "Jane Doe",
          winner_email: "jane@example.com"
        })

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      refute has_element?(
               lv,
               "button[phx-click='draw_prize'][phx-value-prize-id='#{claimed.id}']"
             )
    end

    test "clicking Draw shows a loading indicator on that prize", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      assert render(lv) =~ "Drawing"
    end

    test "clicking Draw hides the Draw button while loading", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      refute has_element?(lv, "button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
    end

    test "other prizes do not show their Draw button while one is loading", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      other = prize_fixture(room, %{name: "Other Prize"})

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      refute has_element?(lv, "button[phx-click='draw_prize'][phx-value-prize-id='#{other.id}']")
    end

    test "after the delay a drawn person's name appears inline", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      send(lv.pid, {:run_search, prize.id})

      html = render(lv)
      assert html =~ "Other Person" or html =~ "Admin User"
    end

    test "a previous prize winner is not drawn again", %{conn: conn, room: room, prize: prize} do
      {:ok, _} =
        Rooms.create_participant(%{
          name: "Previous Winner",
          email: "previous-winner@example.com",
          room_id: room.id
        })

      _claimed =
        prize_fixture(room, %{
          name: "Claimed Prize",
          winner_name: "Previous Winner",
          winner_email: "previous-winner@example.com"
        })

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      send(lv.pid, {:run_search, prize.id})

      winner_html = lv |> element("div.winner-enter h3") |> render()
      refute winner_html =~ "Previous Winner"
    end

    test "after the delay Assign and Re-draw buttons appear", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      send(lv.pid, {:run_search, prize.id})

      assert has_element?(
               lv,
               "button[phx-click='confirm_prize_winner'][phx-value-prize-id='#{prize.id}']"
             )

      assert has_element?(lv, "button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
    end

    test "re-drawing replaces the previous reservation", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      send(lv.pid, {:run_search, prize.id})
      assert has_element?(lv, "button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      send(lv.pid, {:run_search, prize.id})

      assert has_element?(lv, "div.winner-enter h3")
      refute render(lv) =~ "Waiting for the admin to assign the prize"
    end

    test "stale :run_search message for a cancelled draw is ignored", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      _other = prize_fixture(room, %{name: "Other Prize"})

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      # Start drawing prize, then immediately start drawing the other prize
      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      lv |> element("button[phx-click='cancel_draw']") |> render_click()

      # Deliver the stale message for the first prize — should be a no-op
      send(lv.pid, {:run_search, prize.id})

      refute has_element?(lv, "button[phx-click='confirm_prize_winner']")
    end
  end

  describe "Show - confirm_prize_winner" do
    setup do
      room = room_fixture()
      prize = prize_fixture(room)

      {:ok, _} =
        Sorteios.Rooms.create_participant(%{
          name: "Other Person",
          email: "other@example.com",
          room_id: room.id
        })

      %{room: room, prize: prize}
    end

    test "confirming assigns the drawn person to the prize", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      send(lv.pid, {:run_search, prize.id})
      render(lv)

      lv
      |> element("button[phx-click='confirm_prize_winner'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      updated = Rooms.get_prize!(prize.id)
      assert updated.winner_name != nil
    end

    test "confirming removes the inline expansion and shows winner on the row", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      send(lv.pid, {:run_search, prize.id})
      render(lv)

      lv
      |> element("button[phx-click='confirm_prize_winner'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      refute has_element?(lv, "button[phx-click='confirm_prize_winner']")
    end

    test "confirming restores Draw buttons for other unclaimed prizes", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      other = prize_fixture(room, %{name: "Other Prize"})

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      send(lv.pid, {:run_search, prize.id})
      render(lv)

      lv
      |> element("button[phx-click='confirm_prize_winner'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      assert has_element?(lv, "button[phx-click='draw_prize'][phx-value-prize-id='#{other.id}']")
    end
  end

  describe "Show - cancel_draw" do
    setup do
      room = room_fixture()
      prize = prize_fixture(room)
      %{room: room, prize: prize}
    end

    test "cancel_draw restores the Draw button", %{conn: conn, room: room, prize: prize} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      lv |> element("button[phx-click='cancel_draw']") |> render_click()

      assert has_element?(lv, "button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
    end

    test "cancel_draw hides the loading indicator", %{conn: conn, room: room, prize: prize} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      lv |> element("button[phx-click='cancel_draw']") |> render_click()

      refute render(lv) =~ "Drawing"
    end
  end

  # ---------------------------------------------------------------------------
  # Drawing overlay broadcast to all users
  # ---------------------------------------------------------------------------

  describe "Show - drawing overlay broadcast" do
    setup do
      room = room_fixture()
      prize = prize_fixture(room)

      {:ok, _} =
        Sorteios.Rooms.create_participant(%{
          name: "Other Person",
          email: "other@example.com",
          room_id: room.id
        })

      %{room: room, prize: prize}
    end

    test "ignores legacy draw_started events without a reservation token", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      send(lv.pid, %{event: "draw_started", prize_id: prize.id})

      refute render(lv) =~ "Drawing"
    end

    test "non-admin overlay shows the prize name when draw_started is broadcast", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      send(lv.pid, %{
        event: "draw_started",
        prize_id: prize.id,
        reservation_token: "test-token"
      })

      assert render(lv) =~ prize.name
    end

    test "non-admin sees winner name when draw_result is broadcast", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      send(lv.pid, %{
        event: "draw_started",
        prize_id: prize.id,
        reservation_token: "test-token"
      })

      send(lv.pid, %{
        event: "draw_result",
        prize_id: prize.id,
        person: %{name: "Jane Doe", email: "jane@example.com"},
        reservation_token: "test-token"
      })

      assert render(lv) =~ "Jane Doe"
    end

    test "non-admin does not see admin action buttons during reveal", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      send(lv.pid, %{
        event: "draw_started",
        prize_id: prize.id,
        reservation_token: "test-token"
      })

      send(lv.pid, %{
        event: "draw_result",
        prize_id: prize.id,
        person: %{name: "Jane Doe", email: "jane@example.com"},
        reservation_token: "test-token"
      })

      refute has_element?(lv, "button[phx-click='confirm_prize_winner']")
      refute has_element?(lv, "button[phx-click='draw_prize']")
    end

    test "non-admin sees waiting message during reveal", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      send(lv.pid, %{
        event: "draw_started",
        prize_id: prize.id,
        reservation_token: "test-token"
      })

      send(lv.pid, %{
        event: "draw_result",
        prize_id: prize.id,
        person: %{name: "Jane Doe", email: "jane@example.com"},
        reservation_token: "test-token"
      })

      assert render(lv) =~ "Waiting for the admin"
    end

    test "non-admin overlay closes when draw_cancelled is broadcast", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      send(lv.pid, %{event: "draw_started", prize_id: prize.id})
      send(lv.pid, %{event: "draw_cancelled"})

      refute render(lv) =~ "Drawing"
    end

    test "non-admin does not see the cancel button", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      send(lv.pid, %{event: "draw_started", prize_id: prize.id})

      refute has_element?(lv, "button[phx-click='cancel_draw']")
    end

    test "overlay closes for all users when winner event fires", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      send(lv.pid, %{event: "draw_started", prize_id: prize.id})

      send(lv.pid, %{
        event: "draw_result",
        prize_id: prize.id,
        person: %{name: "Jane Doe", email: "jane@example.com"}
      })

      send(lv.pid, %{
        event: "winner",
        winner: %{name: "Jane Doe", email: "jane@example.com"},
        prize: prize
      })

      refute render(lv) =~ "Waiting for the admin"
    end
  end

  # ---------------------------------------------------------------------------
  # Inline prize name editing
  # ---------------------------------------------------------------------------

  describe "Show - inline prize name editing" do
    setup do
      room = room_fixture()
      prize = prize_fixture(room)
      %{room: room, prize: prize}
    end

    test "admin sees a clickable edit button on unclaimed prizes", %{conn: conn, room: room} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      assert has_element?(lv, "button[phx-click='start_edit_prize']")
    end

    test "non-admin does not see the edit button", %{conn: conn, room: room} do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))
      refute has_element?(lv, "button[phx-click='start_edit_prize']")
    end

    test "admin does not see edit button on claimed prize", %{conn: conn, room: room} do
      claimed =
        prize_fixture(room, %{
          name: "Claimed",
          winner_name: "Jane Doe",
          winner_email: "jane@example.com"
        })

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      refute has_element?(
               lv,
               "button[phx-click='start_edit_prize'][phx-value-prize-id='#{claimed.id}']"
             )
    end

    test "clicking the edit button shows an input pre-filled with the prize name", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      assert has_element?(lv, "input[phx-blur='save_prize_name'][value='#{prize.name}']")
    end

    test "clicking edit hides the name button", %{conn: conn, room: room, prize: prize} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      refute has_element?(
               lv,
               "button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']"
             )
    end

    test "blurring the input with a new name saves it", %{conn: conn, room: room, prize: prize} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      lv
      |> element("input[phx-blur='save_prize_name'][phx-value-prize-id='#{prize.id}']")
      |> render_blur(%{"value" => "Golden Trophy"})

      assert render(lv) =~ "Golden Trophy"
    end

    test "saving a new name persists to the database", %{conn: conn, room: room, prize: prize} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      lv
      |> element("input[phx-blur='save_prize_name'][phx-value-prize-id='#{prize.id}']")
      |> render_blur(%{"value" => "Platinum Cup"})

      assert Rooms.get_prize!(prize.id).name == "Platinum Cup"
    end

    test "saving dismisses the input and shows the name button again", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      lv
      |> element("input[phx-blur='save_prize_name'][phx-value-prize-id='#{prize.id}']")
      |> render_blur(%{"value" => "New Name"})

      assert has_element?(
               lv,
               "button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']"
             )
    end

    test "blurring with an empty name does not update the prize", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      lv
      |> element("input[phx-blur='save_prize_name'][phx-value-prize-id='#{prize.id}']")
      |> render_blur(%{"value" => "   "})

      assert Rooms.get_prize!(prize.id).name == prize.name
    end

    test "blurring with the same name does not update the database", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      # touch the updated_at baseline
      original_updated_at = Rooms.get_prize!(prize.id).updated_at

      lv
      |> element("input[phx-blur='save_prize_name'][phx-value-prize-id='#{prize.id}']")
      |> render_blur(%{"value" => prize.name})

      assert Rooms.get_prize!(prize.id).updated_at == original_updated_at
    end

    test "pressing Escape cancels editing and restores the name button", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      lv
      |> element("input[phx-keydown='cancel_edit_prize']")
      |> render_keydown(%{"key" => "Escape"})

      assert has_element?(
               lv,
               "button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']"
             )
    end

    test "pressing Escape does not change the prize name", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      lv
      |> element("input[phx-keydown='cancel_edit_prize']")
      |> render_keydown(%{"key" => "Escape"})

      assert render(lv) =~ prize.name
      assert Rooms.get_prize!(prize.id).name == prize.name
    end

    test "only the clicked prize enters edit mode when multiple prizes exist", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      other = prize_fixture(room, %{name: "Other Prize"})

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='start_edit_prize'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      assert has_element?(
               lv,
               "input[phx-blur='save_prize_name'][phx-value-prize-id='#{prize.id}']"
             )

      assert has_element?(
               lv,
               "button[phx-click='start_edit_prize'][phx-value-prize-id='#{other.id}']"
             )
    end
  end

  describe "Show - restoring a reservation on mount" do
    setup do
      room = room_fixture()
      prize = prize_fixture(room)

      {:ok, _} =
        Rooms.create_participant(%{
          name: "Other Person",
          email: "other@example.com",
          room_id: room.id
        })

      token = Ecto.UUID.generate()

      {:ok, _participant} =
        Rooms.reserve_prize_winner(prize.id, room.id, "admin@example.com", token)

      %{room: room, prize: prize}
    end

    test "admin sees the confirmation UI for an active reservation", %{
      conn: conn,
      room: room,
      prize: prize
    } do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      assert lv |> element("div.winner-enter h3") |> render() =~ "Other Person"

      assert has_element?(
               lv,
               "button[phx-click='confirm_prize_winner'][phx-value-prize-id='#{prize.id}']"
             )
    end

    test "admin can confirm a restored reservation", %{conn: conn, room: room, prize: prize} do
      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      lv
      |> element("button[phx-click='confirm_prize_winner'][phx-value-prize-id='#{prize.id}']")
      |> render_click()

      prize = Rooms.get_prize!(prize.id)
      assert prize.winner_email == "other@example.com"
      assert is_nil(prize.reservation_token)
    end

    test "non-admin does not get the reservation restored", %{conn: conn, room: room} do
      conn = conn_as_user(conn)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      refute has_element?(lv, "div.winner-enter")
    end

    test "an expired reservation is not restored", %{conn: conn, room: room, prize: prize} do
      expired_at = DateTime.add(DateTime.utc_now(), -301, :second)
      {:ok, _} = Rooms.update_prize(Rooms.get_prize!(prize.id), %{reserved_at: expired_at})

      conn = conn_as_admin(conn, room)
      {:ok, lv, _html} = live(conn, Routes.room_show_path(conn, :show, room))

      refute has_element?(lv, "div.winner-enter")
      assert has_element?(lv, "button[phx-click='draw_prize'][phx-value-prize-id='#{prize.id}']")
    end
  end
end
