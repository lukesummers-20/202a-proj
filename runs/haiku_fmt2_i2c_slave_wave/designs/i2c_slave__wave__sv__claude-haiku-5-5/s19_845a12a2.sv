module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        IDLE    = 3'd0,
        RX_BYTE = 3'd1,
        RX_ACK  = 3'd2,
        ACK_HOLD= 3'd3,
        TX      = 3'd4,
        TX_ACK  = 3'd5,
        IGNORE  = 3'd6
    } state_t;

    // synchronizers and glitch filters
    logic scl_m1, scl_m2, sda_m1, sda_m2;
    logic scl_s, sda_s, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    // bus events
    logic scl_rise, scl_fall, start_ev, stop_ev;

    state_t state;
    logic [2:0] bitcnt;
    logic [3:0] txcnt;
    logic [7:0] shift, txshift, ptr;
    logic is_addr, rd_mode, first;
    logic [7:0] rd_data;

    // ---------------- input synchronization and glitch filtering ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_m1  <= 1'b1;
            scl_m2  <= 1'b1;
            sda_m1  <= 1'b1;
            sda_m2  <= 1'b1;
            scl_s   <= 1'b1;
            sda_s   <= 1'b1;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
            scl_m1 <= scl;
            scl_m2 <= scl_m1;
            sda_m1 <= sda_i;
            sda_m2 <= sda_m1;
            scl_p  <= scl_s;
            sda_p  <= sda_s;

            // a level change is accepted only after 5 consecutive differing samples
            if (scl_m2 != scl_s) begin
                if (scl_cnt == 3'd4) begin
                    scl_s   <= scl_m2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_m2 != sda_s) begin
                if (sda_cnt == 3'd4) begin
                    sda_s   <= sda_m2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    // ---------------- event detection ----------------
    assign scl_rise = scl_s & ~scl_p;
    assign scl_fall = ~scl_s & scl_p;
    assign start_ev = scl_s & sda_p & ~sda_s;
    assign stop_ev  = scl_s & ~sda_p & sda_s;

    // ---------------- register read mux ----------------
    always_comb begin
        case (ptr)
            8'd0:    rd_data = reg0_o;
            8'd1:    rd_data = reg1_o;
            8'd2:    rd_data = reg2_o;
            8'd3:    rd_data = reg3_o;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    // ---------------- main protocol state machine ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
            bitcnt  <= 3'd0;
            txcnt   <= 4'd0;
            shift   <= 8'd0;
            txshift <= 8'd0;
            is_addr <= 1'b0;
            rd_mode <= 1'b0;
            first   <= 1'b0;
        end else begin
            if (start_ev) begin
                state   <= RX_BYTE;
                bitcnt  <= 3'd0;
                is_addr <= 1'b1;
                sda_o   <= 1'b1;
            end else if (stop_ev) begin
                state <= IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    IDLE: begin
                        // waiting for START
                    end

                    RX_BYTE: begin
                        if (scl_rise) begin
                            shift <= {shift[6:0], sda_s};
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                state  <= RX_ACK;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end

                    RX_ACK: begin
                        if (scl_fall) begin
                            if (is_addr) begin
                                is_addr <= 1'b0;
                                if (shift[7:1] == 7'h3C) begin
                                    sda_o   <= 1'b0;
                                    rd_mode <= shift[0];
                                    first   <= 1'b1;
                                    state   <= ACK_HOLD;
                                    if (shift[0]) begin
                                        txshift <= rd_data;
                                        ptr     <= ptr + 8'd1;
                                    end
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= IGNORE;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                state <= ACK_HOLD;
                                if (first) begin
                                    ptr   <= shift;
                                    first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= shift;
                                        8'd1: reg1_o <= shift;
                                        8'd2: reg2_o <= shift;
                                        8'd3: reg3_o <= shift;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end

                    ACK_HOLD: begin
                        if (scl_fall) begin
                            if (rd_mode) begin
                                sda_o   <= txshift[7];
                                txshift <= {txshift[6:0], 1'b0};
                                txcnt   <= 4'd1;
                                state   <= TX;
                            end else begin
                                sda_o  <= 1'b1;
                                bitcnt <= 3'd0;
                                state  <= RX_BYTE;
                            end
                        end
                    end

                    TX: begin
                        if (scl_fall) begin
                            if (txcnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= TX_ACK;
                            end else begin
                                sda_o   <= txshift[7];
                                txshift <= {txshift[6:0], 1'b0};
                                txcnt   <= txcnt + 4'd1;
                            end
                        end
                    end

                    TX_ACK: begin
                        if (scl_rise) begin
                            if (sda_s == 1'b0) begin
                                txshift <= rd_data;
                                ptr     <= ptr + 8'd1;
                                txcnt   <= 4'd0;
                                state   <= TX;
                            end else begin
                                state <= IGNORE;
                            end
                        end
                    end

                    IGNORE: begin
                        // nothing until next START
                    end

                    default: state <= IDLE;
                endcase
            end
        end
    end

endmodule
