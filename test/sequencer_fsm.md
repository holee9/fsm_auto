# Sequencer FSM 모듈 및 테스트벤치 설명서

## 개요

본 문서는 `sequencer_fsm.sv` 모듈과 `sequencer_fsm_tb.sv` 테스트벤치에 대한 상세한 설명서입니다. 이 FSM(Finite State Machine)은 FPGA 기반의 시퀀서 제어를 위해 설계되었으며, LUT RAM을 이용한 명령 시퀀스 실행을 담당합니다.

---

## 1. sequencer_fsm.sv 모듈

### 1.1 모듈 개요

- **파일명**: `sequencer_fsm.sv`
- **목적**: LUT RAM 기반 시퀀스 제어 FSM
- **작성자**: drake.lee
- **검토자**: holee
- **회사**: H&abyz
- **부서**: DR device development
- **버전**: 0.1

### 1.2 주요 기능

- LUT RAM을 통한 명령 시퀀스 실행
- 반복 횟수 및 타이머 기반 제어
- 외부 종료 신호 처리
- 패널, 바이어스, 플러시, 노출, 리드아웃, AED 제어
- 시퀀스 완료 감지 및 루프백

### 1.3 포트 정의

#### 클럭 및 리셋
```systemverilog
input  logic                   clk,              // 시스템 클럭
input  logic                   reset_i,          // 액티브 하이 리셋
```

#### LUT RAM 인터페이스 (RST 상태에서만 사용)
```systemverilog
input  logic                   lut_wen_i,        // LUT 쓰기 인에이블
input  logic [36:0]            lut_write_data_i, // LUT 쓰기 데이터
input  logic                   lut_rden_i,       // LUT 읽기 인에이블
output logic [28:0]            lut_read_data_o,  // LUT 읽기 데이터
```

#### 제어 신호
```systemverilog
input  logic                   config_done_i,    // 설정 완료 신호
input  logic                   exit_signal_i,    // 시퀀스 종료 신호
```

#### FSM 상태 및 상태 출력
```systemverilog
output logic [2:0]             current_state_o,     // 현재 FSM 상태
output logic                   busy_o,              // FSM 비지 표시기
output logic                   sequence_done_o,     // 시퀀스 완료 플래그
```

#### 명령 인에이블 출력
```systemverilog
output logic                   panel_enable_o,      // 패널 안정 상태 인에이블
output logic                   bias_enable_o,       // 백 바이어스 상태 인에이블
output logic                   flush_enable_o,      // 플러시 상태 인에이블
output logic                   expose_enable_o,     // 노출 시간 상태 인에이블
output logic                   readout_enable_o,    // 리드아웃 상태 인에이블
output logic                   aed_enable_o,        // AED 감지 상태 인에이블
```

#### 현재 명령 파라미터
```systemverilog
output logic [7:0]             current_repeat_count_o,  // 현재 반복 횟수
output logic [15:0]            current_data_length_o,   // 현재 데이터 길이
output logic [0:0]             current_eof_o,           // 현재 EOF 플래그
output logic [0:0]             current_sof_o            // 현재 SOF 플래그
```

### 1.4 FSM 상태 정의

| 상태 | 인코딩 | 설명 |
|------|--------|------|
| RST | 3'd0 | 리셋 상태 - LUT RAM 초기화 |
| IDLE | 3'd1 | 아이들 상태 - 다음 명령 준비 |
| PANEL_STABLE | 3'd2 | 패널 안정화 상태 |
| BACK_BIAS | 3'd3 | 백 바이어스 상태 |
| FLUSH | 3'd4 | 플러시 상태 |
| AED_DETECT | 3'd5 | AED 감지 상태 |
| EXPOSE_TIME | 3'd6 | 노출 시간 상태 |
| READOUT | 3'd7 | 리드아웃 상태 |

### 1.5 LUT RAM 구조

#### LUT 데이터 필드 (37비트)
- **[2:0]**: next_state (다음 상태)
- **[10:3]**: repeat_count (반복 횟수)
- **[26:11]**: data_length (데이터 길이)
- **[27]**: eof (시퀀스 종료 플래그)
- **[28]**: sof (시퀀스 시작 플래그)
- **[36:29]**: next_address (다음 주소)

#### LUT RAM 특성
- **깊이**: 256 엔트리 (8비트 주소)
- **폭**: 37비트
- **초기화**: `init.mem` 파일로부터 로드

### 1.6 FSM 동작 시퀀스

#### RST 상태
1. `reset_i` 어써트 시 FSM이 RST 상태로 진입
2. `config_done_i`가 비활성화된 동안 LUT RAM 읽기/쓰기 가능
3. `config_done_i` 활성화 후 IDLE 상태로 전환

#### 명령 실행 상태
1. 각 명령 상태는 `data_length_timer`를 기반으로 실행 시간 제어
2. 타이머가 0에 도달하면 반복 횟수 확인
3. 반복 횟수가 남아있으면 현재 상태에서 반복
4. 반복 완료 시 IDLE 상태로 전환

#### IDLE 상태
1. 현재 명령의 `eof` 플래그 확인
2. EOF인 경우:
   - `exit_signal_i` 활성화 시: 다음 주소로 이동하여 시퀀스 종료
   - 비활성화 시: LUT의 `next_address` 사용
3. EOF가 아닌 경우: 다음 주소의 명령 실행

### 1.7 주요 특징

#### 반복 제어
```systemverilog
if (active_repeat_count > 0) begin
    active_repeat_count <= active_repeat_count - 1;
    current_state_reg   <= current_state_reg;
    data_length_timer   <= data_length_reg;
end
```

#### 종료 신호 처리
```systemverilog
if (exit_signal_i) begin
    next_addr_reg = next_addr_reg + 1'b1;
    sequence_done_reg = 1'b1;
end
```

#### 상태별 인에이블 출력
```systemverilog
assign panel_enable_o   = (current_state_reg == PANEL_STABLE);
assign bias_enable_o    = (current_state_reg == BACK_BIAS);
assign flush_enable_o   = (current_state_reg == FLUSH);
// ... 기타 상태별 출력
```

---

## 2. sequencer_fsm_tb.sv 테스트벤치

### 2.1 테스트벤치 개요

- **파일명**: `sequencer_fsm_tb.sv`
- **목적**: sequencer_fsm 모듈의 기능 검증
- **테스트 범위**: 상태 전환, LUT RAM 동작, 반복/타이머/종료 로직

### 2.2 테스트 시나리오

#### 2.2.1 초기화 테스트
1. 리셋 신호 인가
2. LUT RAM 설정 모드 진입
3. 테스트 시퀀스 데이터 로드

#### 2.2.2 시퀀스 실행 테스트
```systemverilog
// 테스트 시퀀스 예시
lut_write_data_i = pack_lut_entry(PANEL_STABLE, 8'd0, 16'd5, 1'b0, 1'b0, 8'd1);
lut_write_data_i = pack_lut_entry(BACK_BIAS, 8'd3, 16'd10, 1'b0, 1'b0, 8'd2);
lut_write_data_i = pack_lut_entry(FLUSH, 8'd2, 16'd20, 1'b0, 1'b0, 8'd3);
// ... 추가 명령들
```

#### 2.2.3 종료 신호 테스트
```systemverilog
repeat(500) @(posedge clk);
exit_signal_i = 1'b1;
wait (sequence_done_o == 1'b1);
```

### 2.3 헬퍼 함수

#### LUT 엔트리 패킹 함수
```systemverilog
function automatic logic [36:0] pack_lut_entry(
    input logic [2:0] next_state_in,
    input logic [7:0] repeat_count_in,
    input logic [15:0] data_length_in,
    input logic [0:0] eof_in,
    input logic [0:0] sof_in,
    input logic [7:0] next_address_in
);
```

#### 상태 문자열 변환 함수
```systemverilog
function string state_to_str(input logic [2:0] state);
    case (state)
        3'd0: state_to_str = "RST";
        3'd1: state_to_str = "IDLE";
        // ... 기타 상태들
    endcase
endfunction
```

### 2.4 모니터링 및 디버깅

#### 상태 변화 모니터
```systemverilog
$monitor("%0t\t%h\t%b\t%b\t%h\t%d\t%d\t%b\t%b",
         $time, current_state_o, busy_o, sequence_done_o,
         dut.lut_addr_reg, current_repeat_count_o, current_data_length_o,
         current_eof_o, current_sof_o);
```

#### 파형 덤프 설정
```systemverilog
$dumpfile("sequencer_fsm_tb.vcd");
$dumpvars(0, sequencer_fsm_tb);
```

### 2.5 검증 포인트

1. **리셋 동작**: RST 상태로 올바른 초기화
2. **LUT RAM 쓰기/읽기**: 설정 데이터의 정확한 저장 및 읽기
3. **상태 전환**: 각 명령 상태 간의 올바른 전환
4. **타이머 동작**: `data_length` 기반 타이머 감소
5. **반복 제어**: `repeat_count` 기반 명령 반복
6. **시퀀스 완료**: EOF 감지 및 `sequence_done_o` 신호
7. **종료 신호**: `exit_signal_i`에 따른 시퀀스 종료

---

## 3. 사용 가이드

### 3.1 컴파일 및 시뮬레이션

#### Vivado 시뮬레이션
```bash
# 컴파일
xvlog -sv sequencer_fsm.sv sequencer_fsm_tb.sv

# 시뮬레이션 실행
xsim sequencer_fsm_tb -runall
```

#### ModelSim 시뮬레이션
```bash
# 라이브러리 생성
vlib work

# 컴파일
vlog -sv sequencer_fsm.sv sequencer_fsm_tb.sv

# 시뮬레이션 실행
vsim -t ps sequencer_fsm_tb
run -all
```

### 3.2 설정 파일

#### init.mem 파일 형식
```
00032002
00005183
0000F084
00032046
00028047
08005041
```
각 라인은 37비트 LUT 데이터를 16진수로 표현

### 3.3 검증 방법

1. **기능 검증**: 각 상태에서의 출력 신호 확인
2. **타이밍 검증**: 클럭 엣지에서의 상태 전환 확인
3. **시퀀스 검증**: 전체 시퀀스의 올바른 실행 확인
4. **예외 처리**: 잘못된 입력에 대한 FSM 반응 확인

---

## 4. 트러블슈팅

### 4.1 일반적인 문제들

#### LUT RAM 초기화 문제
- **증상**: FSM이 예상과 다른 상태로 전환
- **원인**: `init.mem` 파일의 잘못된 데이터 형식
- **해결책**: 37비트 데이터의 올바른 패킹 확인

#### 타이머 동작 문제
- **증상**: 명령이 예상보다 길거나 짧게 실행
- **원인**: `data_length` 값 설정 오류
- **해결책**: LUT 데이터의 `data_length` 필드 확인

#### 종료 신호 처리 문제
- **증상**: `exit_signal_i` 활성화 시 FSM이 반응하지 않음
- **원인**: EOF 상태가 아닌 명령에서 종료 신호 인가
- **해결책**: EOF 플래그가 설정된 명령에서만 종료 신호 사용

### 4.2 디버깅 팁

1. **파형 분석**: VCD 파일을 통한 신호 타이밍 확인
2. **로그 분석**: `$display` 및 `$monitor` 출력 확인
3. **단계별 검증**: 각 상태별로 개별 테스트 수행
4. **경계 조건 테스트**: 최대/최소 값에서의 동작 확인

---

## 5. 확장 및 수정 가이드

### 5.1 새로운 상태 추가

1. `fsm_config.yaml`에 새 상태 정의 추가
2. FSM 상태 파라미터에 새 상태 추가
3. 상태별 출력 로직 수정
4. 테스트벤치에 새 상태 테스트 추가

### 5.2 LUT 필드 확장

1. LUT 데이터 폭 조정 (현재 37비트)
2. 필드 추출 로직 수정
3. 패킹/언패킹 함수 업데이트
4. 테스트벤치의 헬퍼 함수 수정

### 5.3 성능 최적화

1. **타이밍 최적화**: 크리티컬 패스 분석 및 파이프라인 추가
2. **리소스 최적화**: LUT RAM 크기 조정
3. **전력 최적화**: 클럭 게이팅 추가

---

## 6. 참고 문서

- `fsm_config.yaml`: FSM 상태 설정 파일
- `fsm_lut_ram_data.yaml`: LUT RAM 초기 데이터 파일
- `code_rules.md`: 코딩 규칙 및 가이드라인
- `sequenc.md`: 기능 구현 요구사항

---

## 7. 변경 이력

| 버전 | 날짜 | 변경 내용 | 작성자 |
|------|------|-----------|--------|
| 0.0 | 2025-05-20 | 초기 버전 | drake.lee |
| 0.1 | 2025-05-20 | LUT RAM 초기화 및 상태 전환 로직 추가 | drake.lee |

---

*이 문서는 FPGA 설계 및 검증 가이드라인에 따라 작성되었습니다.*