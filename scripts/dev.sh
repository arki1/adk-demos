#!/usr/bin/env bash

case $1 in
    agent)
        adk web agents
    ;;
    front|frontend)
        pushd cmd/app
        python app.py
    ;;
    *)
        echo "Usage $0 [agent | front]"
    ;;
esac

