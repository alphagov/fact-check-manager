require "rails_helper"
require "notifications/client"

RSpec.describe "FactCheckResponse", type: :request do
  before do
    @notify_client_spy = instance_spy(Notifications::Client)
    allow(Services).to receive(:notify_api).and_return(@notify_client_spy)
  end

  RSpec.shared_examples "Notify email service" do
    context "Notify email success" do
      context "personalisation" do
        it "sends the source title" do
          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "true", body: "" } }

          expect(@notify_client_spy).to have_received(:send_email)
                                          .with(hash_including(personalisation: hash_including(content_title: "Important update")))
                                          .exactly(1).times
        end

        it "sends the users signon name" do
          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "true", body: "" } }

          expect(@notify_client_spy).to have_received(:send_email)
                                          .with(hash_including(personalisation: hash_including(responder_name: "Ada Lovelace")))
                                          .exactly(1).times
        end

        it "sends the fact check link" do
          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "true", body: "" } }

          expected_link = "#{Plek.external_url_for('fact-check-manager')}#{compare_path(request.source_app, request.source_id)}?utm_campaign=fact_check&utm_content=respond_to_fact_check&utm_medium=email&utm_source=notify&utm_term=spoc"
          expect(@notify_client_spy).to have_received(:send_email)
                                          .with(hash_including(personalisation: hash_including(non_tokenised_link: expected_link)))
                                          .exactly(1).times
        end

        it "includes the formatted response body if the fact check is not accepted" do
          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "false", body: "The fact check is not acceptable" } }

          expect(@notify_client_spy).to have_received(:send_email)
                                          .with(hash_including(
                                                  personalisation: hash_including(
                                                    reason_for_rejection: "^The fact check is not acceptable",
                                                  ),
                                                ))
                                          .exactly(1).times
        end

        it "prefixes each line of a multi-line response body with `^` so Notify renders it as a block quote" do
          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "false", body: "First problem\nSecond problem\nThird problem" } }

          expect(@notify_client_spy).to have_received(:send_email)
                                          .with(hash_including(
                                                  personalisation: hash_including(
                                                    reason_for_rejection: "^First problem\n^Second problem\n^Third problem",
                                                  ),
                                                ))
                                          .exactly(1).times
        end

        it "does not include the response body if the fact check is accepted" do
          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "true", body: "The fact check is not acceptable" } }

          expect(@notify_client_spy).not_to have_received(:send_email)
                                          .with(hash_including(
                                                  personalisation: hash_including(
                                                    reason_for_rejection: "The fact check is not acceptable",
                                                  ),
                                                ))
        end
      end
    end

    context "Notify email failure" do
      it "displays an error if the accepted response email fails to send" do
        fake_response = double("response", code: 500, body: "Simulated Notify Error")
        specific_error = Notifications::Client::RequestError.new(fake_response)
        allow(@notify_client_spy).to receive(:send_email).and_raise(specific_error)
        allow(GovukError).to receive(:notify)

        post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true", body: "" } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_verification.notify_submission_error"))
        expect(GovukError).to have_received(:notify).with(
          specific_error,
          extra: hash_including(
            source_app: request.source_app,
            source_id: request.source_id,
            request_id: be_present,
          ),
        )
      end

      it "keeps the response, displays an error and reports it if Notify cannot be reached" do
        allow(@notify_client_spy).to receive(:send_email).and_raise(Net::ReadTimeout)
        allow(GovukError).to receive(:notify)

        post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true", body: "" } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_verification.notify_submission_error"))
        expect(Response.count).to eq(1)
        expect(GovukError).to have_received(:notify).with(instance_of(Net::ReadTimeout), extra: anything)
      end
    end
  end

  context "signed in user who is a collaborator" do
    let(:current_user) { GDS::SSO.test_user = FactoryBot.create(:user, :full, name: "Ada Lovelace") }
    let(:request) do
      FactoryBot.create(
        :request,
        :with_collaborator,
        collaborator: current_user,
        previous_content: { "test_id" => { "heading" => "Test Heading", "body" => "<div>This is the unchanged line.</div><div>This line will be changed</div>" } },
        current_content: { "test_id" => { "heading" => "Test Heading", "body" => "<div>This is the unchanged line.</div><div>This line has changes</div>" } },
      )
    end

    describe "GET /respond" do
      it "returns 404 when no request exists for the given source_app and source_id" do
        get respond_path(source_app: "invalid", source_id: "invalid")

        expect(response).to have_http_status(:not_found)
      end

      it "renders the response form" do
        get respond_path(source_app: request.source_app, source_id: request.source_id)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_response.heading"))
      end

      it "shows the already submitted page when visiting respond for a request with a response" do
        create(:response, request: request)

        get respond_path(source_app: request.source_app, source_id: request.source_id)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_already_submitted.heading"))
      end
    end

    describe "POST /respond" do
      it "returns 404 when no request exists for the given source_app and source_id" do
        post respond_path(source_app: "invalid", source_id: "invalid")

        expect(response).to have_http_status(:not_found)
      end

      it "renders the response form empty when no params are provided" do
        post respond_path(source_app: request.source_app, source_id: request.source_id)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_response.heading"))
      end

      it "renders the response form with retained body content when params are provided" do
        post respond_path(source_app: request.source_app, source_id: request.source_id, fact_check_response: { accepted: false, body: "Hello World" })

        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Hello World")
      end

      it "shows the already submitted page when visiting respond for a request with a response" do
        create(:response, request: request)

        get respond_path(source_app: request.source_app, source_id: request.source_id)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_already_submitted.heading"))
      end
    end

    describe "POST /verify-response" do
      it "returns 404 when no request exists for the given source_app and source_id" do
        post verify_response_path(source_app: "invalid", source_id: "invalid"),
             params: { fact_check_response: { accepted: "true" } }

        expect(response).to have_http_status(:not_found)
      end

      it "renders the verification page when accepted is provided and true" do
        post verify_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true" } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_verification.heading"))
      end

      it "re-renders the response form with errors when accepted is blank" do
        post verify_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "" } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("activerecord.errors.models.response.attributes.accepted.not_boolean"))
      end

      it "re-renders the response form with errors when incorrect and body is blank" do
        post verify_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "false", body: "" } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("activerecord.errors.models.response.attributes.body.blank"))
      end

      it "re-renders the response form with errors when body is over the maximum length" do
        post verify_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "false", body: "a" * 9001 } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("activerecord.errors.models.response.attributes.body.too_long"))
        expect(response.body).not_to include(I18n.t("activerecord.errors.models.response.attributes.body.blank"))
        expect(response.body).not_to include(I18n.t("fact_check_verification.heading"))
      end

      it "does not require body when accepted is true" do
        post verify_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true", body: "" } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_verification.heading"))
        expect(response.body).not_to include(I18n.t("activerecord.errors.models.response.attributes.body.blank"))
      end
    end

    describe "POST /confirm-response" do
      before do
        allow(PublisherApiService).to receive(:post_fact_check_response)
                                        .and_return(double(code: 200))
        allow(@notify_client_spy).to receive(:send_email)
      end

      include_examples "Notify email service"

      it "returns 404 when no request exists for the given source_app and source_id" do
        post confirm_response_path(source_app: "invalid", source_id: "invalid"),
             params: { fact_check_response: { accepted: "true" } }

        expect(response).to have_http_status(:not_found)
      end

      it "creates a response and renders the submitted page on success" do
        post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true", body: "" } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_submitted.fact_check_submitted"))
        expect(Response.count).to eq(1)
      end

      it "calls the PublisherApiService" do
        post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true", body: "" } }

        expect(PublisherApiService).to have_received(:post_fact_check_response)
      end

      it "attaches the response to the most recent request when multiple exist for the same source" do
        older_request = FactoryBot.create(
          :request,
          :with_collaborator,
          collaborator: current_user,
          source_app: request.source_app,
          source_id: request.source_id,
          created_at: 2.days.ago,
        )

        post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true", body: "" } }

        expect(response).to have_http_status(:ok)
        expect(request.reload.response).to be_present
        expect(older_request.reload.response).to be_nil
      end

      context "Publisher API failure" do
        before { allow(GovukError).to receive(:notify) }

        it "rolls back the response when the API fails" do
          allow(PublisherApiService).to receive(:post_fact_check_response)
                                          .and_raise(GdsApi::HTTPErrorResponse.new(422, "", "forced test error"))

          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "true", body: "" } }

          expect(response).to have_http_status(:ok)
          expect(response.body).to include(I18n.t("fact_check_verification.api_submission_error"))
          expect(Response.count).to eq(0)
        end

        it "reports the failure to Sentry as a message with context" do
          allow(PublisherApiService).to receive(:post_fact_check_response)
                                          .and_raise(GdsApi::HTTPErrorResponse.new(422, "", "forced test error"))

          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "true", body: "" } }

          expect(GovukError).to have_received(:notify).with(
            "Failed to send fact check response to Publisher",
            extra: hash_including(
              source_app: request.source_app,
              source_id: request.source_id,
              request_id: be_present,
              error_class: "GdsApi::HTTPErrorResponse",
              status_code: 422,
            ),
          )
        end

        it "reports a 503 from Publisher as a message so Sentry does not drop it" do
          allow(PublisherApiService).to receive(:post_fact_check_response)
                                          .and_raise(GdsApi::HTTPUnavailable.new(503, "", nil))

          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "true", body: "" } }

          expect(response.body).to include(I18n.t("fact_check_verification.api_submission_error"))
          expect(Response.count).to eq(0)
          expect(GovukError).to have_received(:notify).with(
            "Failed to send fact check response to Publisher",
            extra: hash_including(error_class: "GdsApi::HTTPUnavailable", status_code: 503),
          )
        end

        it "rolls back, displays an error and reports it when Publisher times out" do
          allow(PublisherApiService).to receive(:post_fact_check_response)
                                          .and_raise(GdsApi::TimedOutException)

          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "true", body: "" } }

          expect(response).to have_http_status(:ok)
          expect(response.body).to include(I18n.t("fact_check_verification.api_submission_error"))
          expect(Response.count).to eq(0)
          expect(@notify_client_spy).not_to have_received(:send_email)
          expect(GovukError).to have_received(:notify).with(
            "Failed to send fact check response to Publisher",
            extra: hash_including(error_class: "GdsApi::TimedOutException", status_code: nil),
          )
        end

        it "does not trigger Notify to send the emails when the API fails" do
          allow(PublisherApiService).to receive(:post_fact_check_response)
                                          .and_raise(GdsApi::HTTPErrorResponse.new(422, "", "forced test error"))
          allow(@notify_client_spy).to receive(:send_email)

          post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
               params: { fact_check_response: { accepted: "true", body: "" } }

          expect(response).to have_http_status(:ok)
          expect(@notify_client_spy).not_to have_received(:send_email)
        end
      end

      it "does not create a duplicate response or send notifications when response already exists" do
        create(:response, request: request)

        post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true", body: "" } }

        expect(response).to have_http_status(:ok)
        expect(@notify_client_spy).not_to have_received(:send_email)
        expect(Response.count).to eq(1)
      end
    end
  end

  context "signed in user who is an admin" do
    before do
      GDS::SSO.test_user = FactoryBot.create(:user, :full, permissions: %w[signin govuk_admin], name: "Ada Lovelace")
    end
    let(:collab_user) { FactoryBot.create(:user, email: "test@collab.test") }
    let(:request) do
      FactoryBot.create(
        :request,
        :with_collaborator,
        collaborator: collab_user,
        previous_content: { "test_part" => { "heading" => "body", "body" => "<div>Old content</div>" } },
        current_content: { "test_part" => { "heading" => "body", "body" => "<div>New content</div>" } },
      )
    end

    describe "GET /respond" do
      it "renders the response form" do
        get respond_path(source_app: request.source_app, source_id: request.source_id)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_response.heading"))
      end
    end

    describe "POST /verify-response" do
      it "renders the verification page when accepted is provided and true" do
        post verify_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true" } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_verification.heading"))
      end
    end

    describe "POST /confirm-response" do
      before do
        allow(PublisherApiService).to receive(:post_fact_check_response)
                                        .and_return(double(code: 200))
        allow(@notify_client_spy).to receive(:send_email)
      end

      include_examples "Notify email service"

      it "creates a response and renders the submitted page on success" do
        post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true", body: "" } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_submitted.fact_check_submitted"))
        expect(Response.count).to eq(1)
      end
    end
  end

  context "signed in user who is not an admin or collaborator" do
    before do
      GDS::SSO.test_user = FactoryBot.create(:user, :full, permissions: %w[signin], name: "Ada Lovelace")
    end
    let(:test_user) { FactoryBot.create(:user, email: "test@collab.test") }
    let(:request) do
      FactoryBot.create(
        :request,
        :with_collaborator,
        collaborator: test_user,
        previous_content: { "test_part" => { "heading" => "body", "body" => "<div>Old content</div>" } },
        current_content: { "test_part" => { "heading" => "body", "body" => "<div>New content</div>" } },
      )
    end

    describe "GET /respond" do
      it "renders the response form" do
        get respond_path(source_app: request.source_app, source_id: request.source_id)

        expect(response).to have_http_status(:ok)
      end
    end

    describe "POST /verify-response" do
      it "renders the verify page" do
        post verify_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true" } }

        expect(response).to have_http_status(:ok)
      end
    end

    describe "POST /confirm-response" do
      before do
        allow(PublisherApiService).to receive(:post_fact_check_response)
                                        .and_return(double(code: 200))
        allow(@notify_client_spy).to receive(:send_email)
      end

      include_examples "Notify email service"

      it "creates a response attributed to the signed in user" do
        post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
             params: { fact_check_response: { accepted: "true", body: "" } }

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("fact_check_submitted.fact_check_submitted"))
        expect(Response.last.user).to eq(GDS::SSO.test_user)
        expect(@notify_client_spy).to have_received(:send_email)
      end
    end
  end

  context "when the permission check denies access" do
    let(:request) { FactoryBot.create(:request) }

    before do
      GDS::SSO.test_user = FactoryBot.create(:user, :full, permissions: %w[signin])
      allow_any_instance_of(AuthenticationHelper).to receive(:check_permissions).and_return(false)
    end

    it "does not render the response form" do
      get respond_path(source_app: request.source_app, source_id: request.source_id)

      expect(response).to have_http_status(:forbidden)
    end

    it "does not accept a response" do
      post confirm_response_path(source_app: request.source_app, source_id: request.source_id),
           params: { fact_check_response: { accepted: "true", body: "" } }

      expect(response).to have_http_status(:forbidden)
      expect(Response.count).to eq(0)
    end

    it "does not render the comparison" do
      get compare_path(source_app: request.source_app, source_id: request.source_id)

      expect(response).to have_http_status(:forbidden)
    end
  end
end
