defmodule VideoServerWeb.SessionHTML do
  use VideoServerWeb, :html

  def new(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-sm space-y-6">
        <.header>
          Sign in
          <:subtitle>Use your organisation's slug, email and password.</:subtitle>
        </.header>

        <.form for={@form} id="login-form" action={~p"/login"} class="space-y-4">
          <.input field={@form[:tenant]} label="Organisation" placeholder="acme" required />
          <.input field={@form[:email]} type="email" label="Email" autocomplete="username" required />
          <.input
            field={@form[:password]}
            type="password"
            label="Password"
            autocomplete="current-password"
            required
          />
          <.button class="w-full" phx-disable-with="Signing in…">Sign in</.button>
        </.form>
      </div>
    </Layouts.app>
    """
  end
end
