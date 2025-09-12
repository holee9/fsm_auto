//-----------------------------------------------------------------------------
// Project      : FPGA Sequencer FSM
// File         : sequencer_fsm.sv
// Author       : [drake.lee]
// Reviewer     : [holee]
// Company      : [H&abyz]
// Department   : [DR device development]
// Created      : [2025-05-20]
// Version      : 0.1
// Tool Version : [vivado 2023.1]
// ------------------------------------------------------------------------------
// Revision History :
//   - 0.0 : Initial version.
//   - 0.1 : Added LUT RAM initialization and state transition logic.
// -----------------------------------------------------------------------------
// Description  : 
//   - FPGA finite state machine for sequence control.
//   - Executes command sequences from LUT RAM.
//   - Supports repeat, timer, and exit signal handling.
//   - Used for panel, bias, flush, expose, readout, and AED control.
//-----------------------------------------------------------------------------

`timescale 1ns / 1ps

// Sequencer FSM Module
// - Controls sequence execution based on LUT RAM commands
// - Supports repeat, timer, and exit signal handling
// - LUT RAM read/write in RST state
// - State transitions based on command completion and internal timer

module sequencer_fsm (
    // Clock and Reset
    input  logic                   clk,
    input  logic                   reset_i,                    // Active high reset

    // LUT RAM Interface (RST state only)
    input  logic                   config_done_i,              // Configuration done signal
    input  logic [7:0]             lut_addr_i,
    input  logic                   lut_wen_i,                  // LUT Write Enable
    input  logic [47:0]            lut_write_data_i,           // Data to write to LUT RAM
    input  logic                   lut_rden_i,                 // LUT Read Enable
    output logic [47:0]            lut_read_data_o,            // Data read from LUT RAM

    // Control Signals
    input  logic [2:0]             acq_mode_i,                 // Acquisition mode set
    input  logic [31:0]            expose_size_i,
    input  logic                   exit_signal_i,              // Exit signal to stop sequence

    // FSM State and Status Outputs
    output logic [3:0]             current_state_o,            // Current FSM state
    output logic                   busy_o,                     // FSM busy indicator
    output logic                   sequence_done_o,            // Sequence completion flag

    // Command Enable Outputs
    output logic                   panel_enable_o,             // Panel stable state enable
    output logic                   bias_enable_o,              // Back bias state enable
    output logic                   flush_enable_o,             // Flush state enable
    output logic                   expose_enable_o,            // Expose time state enable
    output logic                   readout_enable_o,           // Readout state enable
    output logic                   aed_enable_o,               // AED detect state enable
    output logic                   reserved1_o,          // Reserved state enable
    output logic                   reserved2_o,         // Reserved state enable

    // Current Command Parameters
    output logic [31:0]            current_repeat_count_o,     // Current repeat count
    output logic [18:0]            current_data_length_o,      // Current data length
    output logic                   current_eof_o,              // Current EOF flag
    output logic                   current_sof_o               // Current SOF flag
);

    // State machine states
//    typedef enum logic [3:0] {RST, PANEL_STABLE, BACK_BIAS, FLUSH, AED_DETECT, EXPOSE_TIME, READOUT, IDLE, UNKOWN8,UNKOWN9,UNKOWN10,UNKOWN11,UNKOWN12,UNKOWN13,UNKOWN14,UNKOWN15} state_type;
    typedef enum logic [2:0] {RST, PANEL_STABLE, BACK_BIAS, FLUSH, AED_DETECT, EXPOSE_TIME, READOUT, IDLE} state_type;
    state_type state = IDLE;                // Current state of the state machine

//    // FSM State Definitions
//    localparam logic [2:0] RST          = 3'd0;     // Reset state
//    localparam logic [2:0] PANEL_STABLE = 3'd1;     // Panel stable state
//    localparam logic [2:0] BACK_BIAS    = 3'd2;     // Back bias state
//    localparam logic [2:0] FLUSH        = 3'd3;     // Flush state
//    localparam logic [2:0] AED_DETECT   = 3'd4;     // AED detect state
//    localparam logic [2:0] EXPOSE_TIME  = 3'd5;     // Expose time state
//    localparam logic [2:0] READOUT      = 3'd6;     // Readout state
//    localparam logic [2:0] IDLE         = 3'd7;     // Idle state

    // internal signal latch
    logic [7:0]     s_lut_addr_i;
    logic           s_lut_wen_i;                  // LUT Write Enable
    logic [47:0]    s_lut_write_data_i;           // Data to write to LUT RAM
    logic [47:0]    s_lut_write_data_i_1d;           // Data to write to LUT RAM
    logic           s_lut_rden_i;                 // LUT Read Enable
    logic [47:0]    s_lut_read_data_o;            // Data read from LUT RAM

    logic           s_config_done_i;              // Configuration done signal
    logic [1:0]     s_config_done_dly;            // Configuration done signal

    logic           s_exit_signal_i;              // Exit signal to stop sequence
    logic [31:0]    s_expose_size_i;
    logic [2:0]     s_acq_mode_i;

    // FSM Internal Registers
    logic           fsm_rst;                     // FSM reset signal
    logic [3:0]     current_state_reg;           // Current state register
    logic [7:0]     lut_addr_reg;                // LUT address register
    logic [7:0]     read_addr_reg;                // LUT address register
    logic [7:0]     next_addr_reg;               // Next address register
    logic [31:0]    active_repeat_count;         // Active repeat counter
    logic [18:0]    data_length_reg;             // Data length register
    logic [18:0]    data_length_timer;           // Data length timer
    logic           sequence_done_reg;           // Sequence done register
    logic [0:0]     current_eof_reg;             // Current EOF register
    logic [0:0]     current_sof_reg;             // Current SOF register

    logic           data_length_timer_end;        // Data length timer end flag

    // LUT RAM Read Data Fields
    logic [1:0]     read_reservd;
    logic [3:0]     read_next_state;             // Next state from LUT
    logic [31:0]    read_repeat_count;           // Repeat count from LUT
    logic [18:0]    read_data_length;            // Data length from LUT
    logic [0:0]     read_eof;                    // EOF flag from LUT
    logic [0:0]     read_sof;                    // SOF flag from LUT
    logic [7:0]     read_next_address;           // Next address from LUT
    logic [47:0]    lut_read_data_int;           // Internal LUT read data

    // LUT RAM control signals
    logic [7:0]     s_lut_wr_addr;
    logic [7:0]     s_lut_rd_addr;
    logic [47:0]    s_lut_rd_data;
    logic [47:0]    s_lut_wr_data;
    logic           s_lut_wr_enable;
    logic [1:0]     s_lut_wen_dly;
    logic [1:0]     s_lut_rden_dly;
   
    // LUT RAM Field Assignments
    assign read_reservd         = lut_read_data_int[47:46];
    assign read_sof             = lut_read_data_int[45];
    assign read_eof             = lut_read_data_int[44];
    assign read_next_state      = lut_read_data_int[43:40];
    assign read_next_address    = {s_acq_mode_i,lut_read_data_int[36:32]};
    assign read_repeat_count    = (read_next_state==EXPOSE_TIME) ? s_expose_size_i : {16'd0,lut_read_data_int[31:16]};
    assign read_data_length     = (read_next_state==EXPOSE_TIME) ? {lut_read_data_int[15:0],3'd0} : {3'd0,lut_read_data_int[15:0]};

    // Output Assignments
    assign current_state_o          = current_state_reg;
    assign busy_o                   = (current_state_reg != RST && current_state_reg != IDLE) ? 1'b1 : 1'b0;
    assign current_repeat_count_o   = active_repeat_count;
    assign current_data_length_o    = data_length_timer;

    // State Enable Outputs
    assign panel_enable_o   = (current_state_reg == PANEL_STABLE)   ? 1'b1 : 1'b0;
    assign bias_enable_o    = (current_state_reg == BACK_BIAS)      ? 1'b1 : 1'b0;
    assign flush_enable_o   = (current_state_reg == FLUSH)          ? 1'b1 : 1'b0;
    assign expose_enable_o  = (current_state_reg == EXPOSE_TIME)    ? 1'b1 : 1'b0;
    assign readout_enable_o = (current_state_reg == READOUT)        ? 1'b1 : 1'b0;
    assign aed_enable_o     = (current_state_reg == AED_DETECT)     ? 1'b1 : 1'b0;
    assign reserved1_o      = read_reservd[0];
    assign reserved2_o      = read_reservd[1];
    
    // FSM Reset Logic
    assign fsm_rst = (reset_i || (s_config_done_dly == 2'b01))  ? 1'b1 : 1'b0;


    always_ff @(posedge clk or posedge reset_i) begin
        if (reset_i) begin
            s_lut_wen_i             <= 1'b0;
            s_lut_rden_i            <= 1'b0;
            s_lut_addr_i            <= '0;
            s_lut_write_data_i      <= '0;
            s_lut_write_data_i_1d   <= '0;
            s_config_done_i         <= 1'b0;
            s_exit_signal_i         <= 1'b0;
            s_expose_size_i         <= '0;
            s_acq_mode_i            <= 3'b111;
            // output
            lut_read_data_o         <= '0;
            sequence_done_o         <= 1'b0;
            current_eof_o           <= 1'b0;
            current_sof_o           <= 1'b0;
            s_config_done_dly       <= 2'b0;
            s_lut_rden_dly          <= 2'b0;
            s_lut_wen_dly           <= 2'b0;
        end else begin
            s_lut_addr_i            <= lut_addr_i;
            s_lut_wen_i             <= lut_wen_i;
            s_lut_rden_i            <= lut_rden_i;
            s_lut_write_data_i      <= lut_write_data_i;
            s_lut_write_data_i_1d   <= s_lut_write_data_i;
            s_config_done_i         <= config_done_i;
            s_exit_signal_i         <= exit_signal_i;
            s_expose_size_i         <= expose_size_i;
            s_acq_mode_i            <= acq_mode_i;
            
            // output
            lut_read_data_o         <= s_lut_read_data_o;            
            sequence_done_o         <= sequence_done_reg;
            current_eof_o           <= current_eof_reg[0];
            current_sof_o           <= current_sof_reg[0];
            s_config_done_dly       <= {s_config_done_dly[0],s_config_done_i};
            s_lut_rden_dly          <= {s_lut_rden_dly[0],s_lut_rden_i};
            s_lut_wen_dly           <= {s_lut_wen_dly[0],s_lut_wen_i};
        end
    end

    // Main FSM State Machine
    always_ff @(posedge clk or posedge fsm_rst) begin
        if (fsm_rst) begin
            state                   <= RST;
            current_state_reg       <= RST;
            active_repeat_count     <= 32'd0;
            data_length_reg         <= 19'd0;
            data_length_timer       <= 19'd0;
            data_length_timer_end   <= 1'b0;
        end else begin
            // Decrement data length timer in command states
            if ((current_state_reg != RST && current_state_reg != IDLE) && 
                data_length_timer > 0) begin
                data_length_timer   <= data_length_timer - 1;
            end

            // FSM State Transitions
            case (current_state_reg)
                RST: begin
                    // Stay in RST until config_done_i is asserted
                    if (s_config_done_i) begin
                        current_state_reg <= RST;
                    end else if (data_length_timer == 0) begin
                        current_state_reg <= IDLE;
                    end else begin
                        data_length_timer <= data_length_timer - 1;
                    end
                end

                // Command States: Handle repeat and timer
                PANEL_STABLE, BACK_BIAS, FLUSH, AED_DETECT, EXPOSE_TIME, READOUT: begin
                    if (data_length_timer == 0) begin
                        if (active_repeat_count > 0) begin
                            // Repeat current command
                            active_repeat_count <= active_repeat_count - 1;
                            data_length_timer   <= data_length_reg;
                        end else begin
                            // Command complete, go to IDLE
                            current_state_reg <= IDLE;
                        end
                        
                        data_length_timer_end <= 1'b1;
                    end else begin
                        data_length_timer_end <= 1'b0;
                    end
                end

                IDLE: begin
                    // Stay in IDLE, update address for next command
                    current_state_reg       <= read_next_state;
                    active_repeat_count     <= read_repeat_count;
                    data_length_reg         <= read_data_length;
                    data_length_timer       <= read_data_length;
                    data_length_timer_end   <= 1'b0;
                end

                default: begin
                    // Invalid state, go to IDLE
                    current_state_reg   <= IDLE;
                end
            endcase
        end
    end

    // IDLE State Combinational Logic
    always_comb begin : idle_state_logic
        if (reset_i) begin
            current_eof_reg     <= 1'b0;
            current_sof_reg     <= 1'b0;
            next_addr_reg       <= 8'd0;
            sequence_done_reg   <= 1'b1;
        end else begin
            if (current_state_reg == IDLE) begin
                if (current_eof_reg) begin
                    if (s_exit_signal_i) begin
                        // Exit signal active: increment address and assert sequence_done
                        next_addr_reg       <= next_addr_reg + 1'b1;
                        sequence_done_reg   <= 1'b1;
                    end else begin
                        // Normal operation: use next_address from LUT
                        next_addr_reg       <= read_next_address;
                        sequence_done_reg   <= 1'b0;
                    end
                end else begin
                    next_addr_reg   <= read_next_address;
                end
                
                current_eof_reg     <= read_eof;
                current_sof_reg     <= read_sof;
            end
        end
    end

    // LUT RAM Write/Read Control (RST state only)
    always_ff @(posedge clk or posedge reset_i) begin
        if (reset_i) begin
            lut_addr_reg    <= 8'd0;
            read_addr_reg   <= 8'd0;
        end else begin
            // if (current_state_reg == RST) begin
            //     if (s_config_done_i) begin
            //         lut_addr_reg    <= s_lut_addr_i;
            //     end
            // end else begin
            //     read_addr_reg   <= next_addr_reg;
            // end
            if (s_config_done_i && current_state_reg == RST) begin
                lut_addr_reg    <= s_lut_addr_i;
            end else begin
                read_addr_reg    <= next_addr_reg;
            end
        end
    end

    seq_lut seq_table_inst (
    .a          (s_lut_wr_addr),
    .d          (s_lut_wr_data),
    .dpra       (s_lut_rd_addr),
    .clk        (clk),
    .we         (s_lut_wr_enable),
    .dpo        (s_lut_rd_data)
    );
    
    // assign s_lut_wr_addr = lut_addr_reg;
    // assign s_lut_rd_addr = lut_addr_reg;
    assign s_lut_wr_addr        = (s_config_done_i) ? lut_addr_reg : 8'hFF;
    assign s_lut_rd_addr        = (s_config_done_i) ? lut_addr_reg : read_addr_reg;

    assign s_lut_wr_enable      = ((s_acq_mode_i != s_lut_wr_addr[7:5]) && s_lut_wen_dly == 2'b01) ? 1'b1 : 1'b0;
    assign s_lut_wr_data        = s_lut_write_data_i_1d;
    assign s_lut_read_data_o    = (s_config_done_i && s_lut_rden_dly == 2'b11) ? s_lut_rd_data[47:0] : 48'd0;
    

   // LUT RAM Read Data Assignment
    assign lut_read_data_int = s_lut_rd_data;

    // FSM State Definitions
    always_comb begin : state_label
        case (current_state_reg)
            4'd0 : begin state <= RST           ; end
            4'd1 : begin state <= PANEL_STABLE  ; end
            4'd2 : begin state <= BACK_BIAS     ; end
            4'd3 : begin state <= FLUSH         ; end
            4'd4 : begin state <= AED_DETECT    ; end
            4'd5 : begin state <= EXPOSE_TIME   ; end
            4'd6 : begin state <= READOUT       ; end
            4'd7 : begin state <= IDLE          ; end
//            default : begin state <= UNKOWN8    ; end
        endcase
    end
    


endmodule