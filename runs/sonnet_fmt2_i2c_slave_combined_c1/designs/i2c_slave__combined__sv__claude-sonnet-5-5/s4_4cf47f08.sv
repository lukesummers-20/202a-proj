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

    // ---------------- synchronizer + glitch filter ----------------
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;  scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            // need 6 consecutive differing samples to accept a change
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd5) begin
                    scl_f <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd5) begin
                    sda_f <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic start_c, stop_c, scl_rise, scl_fall;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;

    // ---------------- protocol FSM ----------------
    typedef enum logic [2:0] {
        S_IDLE,
        S_ADDR,
        S_WPTR,
        S_WDATA,
        S_RDATA
    } state_t;

    state_t     state;
    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       rw;
    logic       mack;

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0: rd_val = reg0_o;
            8'd1: rd_val = reg1_o;
            8'd2: rd_val = reg2_o;
            8'd3: rd_val = reg3_o;
            8'd4: rd_val = reg4_i;
            8'd5: rd_val = reg5_i;
            8'd6: rd_val = reg6_i;
            8'd7: rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            cnt    <= 4'd0;
            shift  <= 8'd0;
            tx     <= 8'd0;
            ptr    <= 8'd0;
            rw     <= 1'b0;
            mack   <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (state != S_IDLE) begin
                    if (cnt < 4'd8) shift <= {shift[6:0], sda_f};
                    if (state == S_RDATA && cnt == 4'd8) mack <= ~sda_f;
                    if (cnt < 4'd9) cnt <= cnt + 4'd1;
                end
            end else if (scl_fall) begin
                case (state)
                    S_ADDR, S_WPTR, S_WDATA: begin
                        if (cnt == 4'd8) begin
                            // byte complete: decide acknowledge
                            if (state == S_ADDR) begin
                                if (shift[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    rw    <= shift[0];
                                end else begin
                                    state <= S_IDLE;
                                    sda_o <= 1'b1;
                                end
                            end else if (state == S_WPTR) begin
                                ptr   <= shift;
                                sda_o <= 1'b0;
                            end else begin
                                sda_o <= 1'b0;
                                ptr   <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= shift;
                                    8'd1: reg1_o <= shift;
                                    8'd2: reg2_o <= shift;
                                    8'd3: reg3_o <= shift;
                                    default: ;
                                endcase
                            end
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            if (state == S_ADDR) begin
                                if (rw) begin
                                    state <= S_RDATA;
                                    tx    <= rd_val;
                                    ptr   <= ptr + 8'd1;
                                    sda_o <= rd_val[7];
                                end else begin
                                    state <= S_WPTR;
                                end
                            end else if (state == S_WPTR) begin
                                state <= S_WDATA;
                            end
                        end
                    end
                    S_RDATA: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= tx[3'd7 - cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (mack) begin
                                tx    <= rd_val;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rd_val[7];
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
