# frozen_string_literal: true

require "json"
require "net/http"
require "uri"
require_relative "app_store_listing"

# Minimal GitHub issues client for one repository.
class GitHubIssues
  def initialize(repo:, token:, label:, description:)
    @repo = repo
    @token = token
    @label = label
    @description = description
  end

  def open_issue(title)
    query = URI.encode_www_form("state" => "open", "labels" => @label, "per_page" => 100)
    request(Net::HTTP::Get, "/repos/#{@repo}/issues?#{query}").find { |i| i["title"] == title && !i["pull_request"] }
  end

  def ensure_label
    request(Net::HTTP::Get, "/repos/#{@repo}/labels/#{@label}")
  rescue AppStoreListing::Error
    request(Net::HTTP::Post, "/repos/#{@repo}/labels", { "name" => @label, "color" => "d93f0b", "description" => @description })
  end

  def create(title, body)
    request(Net::HTTP::Post, "/repos/#{@repo}/issues", { "title" => title, "body" => body, "labels" => [@label] })
  end

  def comment(number, text)
    request(Net::HTTP::Post, "/repos/#{@repo}/issues/#{number}/comments", { "body" => text })
  end

  def update(number, fields)
    request(Net::HTTP::Patch, "/repos/#{@repo}/issues/#{number}", fields)
  end

  private

  def request(klass, path, body = nil)
    uri = URI("https://api.github.com#{path}")
    req = klass.new(uri)
    req["Authorization"] = "Bearer #{@token}"
    req["Accept"] = "application/vnd.github+json"
    if body
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(body)
    end
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(req) }
    raise AppStoreListing::Error, "GitHub #{klass::METHOD} #{path} answered HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    response.body.to_s.empty? ? {} : JSON.parse(response.body)
  end
end
