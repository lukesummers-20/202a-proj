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
        S_IGN   = 3'd0,
        S_ADDR  = 3'd1,
        S_AACKW = 3'd2,
        S_AACKR = 3'd3,
        S_WR    = 3'd4,
        S_RD    = 3'd5
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic [1:0] scl_s, sda_s;
    logic       scl_f, sda_f, scl_q, sda_q;
    logic [2:0] scl_c, sda_c;

    // bus logic
    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       pending;

    logic [7:0] r0, r1, r2, r3;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0:    rd_data = r0;
            8'd1:    rd_data = r1;
            8'd2:    rd_data = r2;
            8'd3:    rd_data = r3;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_q;
    assign scl_fall = ~scl_f & scl_q;
    assign start_c  = scl_f & scl_q & ~sda_f & sda_q;
    assign stop_c   = scl_f & scl_q & sda_f & ~sda_q;

    logic [2:0] bidx;
    assign bidx = 3'd7 - cnt[2:0];

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s   <= 2'b11;
            sda_s   <= 2'b11;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
            scl_c   <= 3'd0;
            sda_c   <= 3'd0;
            state   <= S_IGN;
            cnt     <= 4'd0;
            shift   <= 8'd0;
            tx      <= 8'd0;
            ptr     <= 8'd0;
            pending <= 1'b0;
            sda_o   <= 1'b1;
            r0      <= 8'd0;
            r1      <= 8'd0;
            r2      <= 8'd0;
            r3      <= 8'd0;
        end else begin
            // synchronizers
            scl_s <= {scl_s[0], scl};
            sda_s <= {sda_s[0], sda_i};

            // glitch filters: need 5 consecutive differing samples
            if (scl_s[1] != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_s[1];
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end

            if (sda_s[1] != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_s[1];
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end

            scl_q <= scl_f;
            sda_q <= sda_f;

            // protocol
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGN;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (state != S_IGN) begin
                    if ((state == S_ADDR || state == S_WR) && cnt < 4'd8)
                        shift <= {shift[6:0], sda_f};
                    if (state == S_RD && cnt == 4'd8 && sda_f) begin
                        state <= S_IGN;
                        sda_o <= 1'b1;
                    end
                    if (cnt != 4'd15)
                        cnt <= cnt + 4'd1;
                end
            end else if (scl_fall) begin
                case (state)
                    S_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (shift[7:1] == 7'h3C) begin
                                sda_o   <= 1'b0;
                                state   <= shift[0] ? S_AACKR : S_AACKW;
                                pending <= 1'b1;
                            end else begin
                                state <= S_IGN;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    S_AACKW: begin
                        if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_WR;
                        end
                    end
                    S_AACKR: begin
                        if (cnt == 4'd9) begin
                            tx    <= rd_data;
                            sda_o <= rd_data[7];
                            cnt   <= 4'd0;
                            state <= S_RD;
                        end
                    end
                    S_WR: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                            if (pending) begin
                                ptr     <= shift;
                                pending <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: r0 <= shift;
                                    8'd1: r1 <= shift;
                                    8'd2: r2 <= shift;
                                    8'd3: r3 <= shift;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    S_RD: begin
                        if (cnt < 4'd8) begin
                            sda_o <= tx[bidx];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                        end else if (cnt == 4'd9) begin
                            tx    <= rd_data;
                            sda_o <= rd_data[7];
                            cnt   <= 4'd0;
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
