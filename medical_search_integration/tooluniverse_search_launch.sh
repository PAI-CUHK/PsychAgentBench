set -e  # 遇到错误时退出

# 配置路径
BASE_DIR="/media/disk2/wenjia"
SEARCH_R1_DIR="$BASE_DIR/Search-R1"
TOOLUNIVERSE_DIR="$BASE_DIR/ToolUniverse"
INTEGRATION_DIR="$BASE_DIR/medical_search_integration"

# 服务器配置
SERVER_HOST="127.0.0.1"
SERVER_PORT="8000"
LOG_DIR="$INTEGRATION_DIR/logs"
LOG_FILE="$LOG_DIR/tooluniverse_search_$(date +%Y%m%d_%H%M%S).log"

# 颜色输出函数
print_info() {
    echo -e "\033[1;34m[INFO]\033[0m $1"
}

print_success() {
    echo -e "\033[1;32m[SUCCESS]\033[0m $1"
}

print_error() {
    echo -e "\033[1;31m[ERROR]\033[0m $1"
}

print_warning() {
    echo -e "\033[1;33m[WARNING]\033[0m $1"
}

# 检查目录
check_directories() {
    print_info "Checking directory structure..."
    
    if [ ! -d "$SEARCH_R1_DIR" ]; then
        print_error "Search-R1 directory not found: $SEARCH_R1_DIR"
        exit 1
    fi
    
    if [ ! -d "$TOOLUNIVERSE_DIR" ]; then
        print_error "ToolUniverse directory not found: $TOOLUNIVERSE_DIR"
        exit 1
    fi
    
    if [ ! -d "$INTEGRATION_DIR" ]; then
        print_error "Integration directory not found: $INTEGRATION_DIR"
        exit 1
    fi
    
    print_success "All directories found"
}

# 设置 Python 路径
setup_python_path() {
    print_info "Setting up Python path..."
    
    export PYTHONPATH="$TOOLUNIVERSE_DIR:$SEARCH_R1_DIR:$INTEGRATION_DIR:$PYTHONPATH"
    
    print_info "PYTHONPATH updated:"
    echo "  - ToolUniverse: $TOOLUNIVERSE_DIR"
    echo "  - Search-R1: $SEARCH_R1_DIR" 
    echo "  - Integration: $INTEGRATION_DIR"
}

# 检查 Python 依赖
check_dependencies() {
    print_info "Checking Python dependencies..."
    
    # 检查关键包
    python3 -c "import tooluniverse" 2>/dev/null || {
        print_error "ToolUniverse not installed or not in PYTHONPATH"
        print_info "Please install: pip install -e $TOOLUNIVERSE_DIR"
        exit 1
    }
    
    python3 -c "import fastapi, uvicorn" 2>/dev/null || {
        print_error "FastAPI/Uvicorn not installed"
        print_info "Please install: pip install fastapi uvicorn"
        exit 1
    }
    
    print_success "Dependencies check passed"
}

# 检查端口
check_port() {
    print_info "Checking port $SERVER_PORT..."
    
    if lsof -Pi :$SERVER_PORT -sTCP:LISTEN -t >/dev/null 2>&1; then
        print_warning "Port $SERVER_PORT is already in use"
        print_info "Killing existing process..."
        lsof -ti:$SERVER_PORT | xargs kill -9 2>/dev/null || true
        sleep 2
    fi
    
    print_success "Port $SERVER_PORT is available"
}

# 创建日志目录
setup_logging() {
    mkdir -p "$LOG_DIR"
    print_info "Logs will be saved to: $LOG_FILE"
}

# 启动服务器
start_server() {
    print_info "Starting ToolUniverse Medical Search Server..."
    print_info "Server will run on: http://$SERVER_HOST:$SERVER_PORT"
    print_info "Health check: http://$SERVER_HOST:$SERVER_PORT/health"
    print_info "Sources list: http://$SERVER_HOST:$SERVER_PORT/sources"
    print_info "Demo search: http://$SERVER_HOST:$SERVER_PORT/search_demo?query=diabetes"
    
    echo "========================================="
    echo "Starting server at $(date)"
    echo "========================================="
    
    cd "$INTEGRATION_DIR"
    
    # 启动服务器并记录日志
    python3 tooluniverse_search_server.py \
        --host "$SERVER_HOST" \
        --port "$SERVER_PORT" \
        2>&1 | tee "$LOG_FILE"
}

# 显示帮助信息
show_help() {
    echo "ToolUniverse Medical Search Server Launch Script"
    echo ""
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  --host HOST     Server host (default: 127.0.0.1)"
    echo "  --port PORT     Server port (default: 8000)"
    echo "  --check         Only check dependencies and exit"
    echo "  --stop          Stop running server"
    echo "  --logs          Show recent logs"
    echo "  --help          Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0                                    # Start with default settings"
    echo "  $0 --host 0.0.0.0 --port 8001       # Custom host and port"
    echo "  $0 --check                          # Check dependencies only"
    echo "  $0 --stop                           # Stop running server"
    echo "  $0 --logs                           # Show recent logs"
}

# 停止服务器
stop_server() {
    print_info "Stopping ToolUniverse Medical Search Server..."
    
    if lsof -Pi :$SERVER_PORT -sTCP:LISTEN -t >/dev/null 2>&1; then
        lsof -ti:$SERVER_PORT | xargs kill -9 2>/dev/null
        print_success "Server stopped successfully"
    else
        print_warning "No server running on port $SERVER_PORT"
    fi
}

# 显示日志
show_logs() {
    if [ -d "$LOG_DIR" ]; then
        print_info "Recent logs from $LOG_DIR:"
        echo "========================================="
        find "$LOG_DIR" -name "*.log" -type f -exec ls -lt {} + | head -5
        echo "========================================="
        
        # 显示最新日志文件的末尾
        latest_log=$(find "$LOG_DIR" -name "*.log" -type f -printf '%T@ %p\n' | sort -n | tail -1 | cut -d' ' -f2-)
        if [ -n "$latest_log" ]; then
            print_info "Latest log content (last 20 lines):"
            tail -20 "$latest_log"
        fi
    else
        print_warning "No log directory found"
    fi
}

# 解析命令行参数
while [[ $# -gt 0 ]]; do
    case $1 in
        --host)
            SERVER_HOST="$2"
            shift 2
            ;;
        --port)
            SERVER_PORT="$2"
            shift 2
            ;;
        --check)
            check_directories
            setup_python_path
            check_dependencies
            print_success "All checks passed!"
            exit 0
            ;;
        --stop)
            stop_server
            exit 0
            ;;
        --logs)
            show_logs
            exit 0
            ;;
        --help|-h)
            show_help
            exit 0
            ;;
        *)
            print_error "Unknown option: $1"
            show_help
            exit 1
            ;;
    esac
done

# 主执行流程
main() {
    print_info "ToolUniverse Medical Search Server Launcher"
    print_info "==========================================="
    
    check_directories
    setup_python_path
    check_dependencies
    check_port
    setup_logging
    start_server
}

# 信号处理
trap 'print_info "Received interrupt signal, stopping server..."; stop_server; exit 0' INT TERM

# 运行主函数
main