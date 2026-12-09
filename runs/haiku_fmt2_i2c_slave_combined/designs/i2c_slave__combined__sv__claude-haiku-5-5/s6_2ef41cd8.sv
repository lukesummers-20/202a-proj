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

    typedef enum logic [3:0] {
        IDLE,     // ignore bus until START
        ADDR,     // receiving address byte
        ACKDRV,   // waiting for low phase to drive ACK
        ACKWAIT,  // ACK driven, waiting for rising edge of 9th pulse
        POST,     // waiting for falling edge after ACK to release / present next byte
        DATA,     // receiving data byte (write transfer)
        TX,       // sending data byte (read transfer)
        TXACK     // waiting for master ACK/NACK sample
    } state_t;

    state_t state;

    logic [7:0] sh;
    logic [7:0] tsh;
    logic [3:0] bcnt;
    logic [7:0] ptr;
    logic       rd_r;
    logic       first_r;
    logic [7:0] rdval;

    logic scl_f, sda_f;
    logic scl_d, sda_d;
    logic rise_ev, fall_ev, start_ev, stop_ev;

    i2c_input_filter u_scl_filt (
        .clk(clk), .rst(rst), .d(scl), .q(scl_f)
    );

    i2c_input_filter u_sda_filt (
        .clk(clk), .rst(rst), .d(sda_i), .q(sda_f)
    );

    always_comb begin
        rise_ev  = scl_f & ~scl_d;
        fall_ev  = ~scl_f & scl_d;
        start_ev = sda_d & ~sda_f & scl_f;
        stop_ev  = ~sda_d & sda_f & scl_f;
    end

    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            sda_o   <= 1'b1;
            sh      <= 8'h00;
            tsh     <= 8'h00;
            bcnt    <= 4'd0;
            ptr     <= 8'h00;
            rd_r    <= 1'b0;
            first_r <= 1'b0;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
            scl_d   <= 1'b1;
            sda_d   <= 1'b1;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;

            if (start_ev) begin
                state <= ADDR;
                bcnt  <= 4'd0;
            end else if (stop_ev) begin
                state <= IDLE;
            end else begin
                case (state)
                    IDLE: begin
                        // nothing to do
                    end

                    ADDR: begin
                        if (rise_ev) begin
                            sh <= {sh[6:0], sda_f};
                            if (bcnt == 4'd7) begin
                                bcnt <= 4'd0;
                                if ({sh[6:0], sda_f} [7:1] == 7'h3C) begin
                                    rd_r    <= {sh[6:0], sda_f} [0];
                                    first_r <= 1'b1;
                                    state   <= ACKDRV;
                                end else begin
                                    state <= IDLE;
                                end
                            end else begin
                                bcnt <= bcnt + 4'd1;
                            end
                        end
                    end

                    ACKDRV: begin
                        if (fall_ev) begin
                            sda_o <= 1'b0;
                            state <= ACKWAIT;
                        end
                    end

                    ACKWAIT: begin
                        if (rise_ev) begin
                            state <= POST;
                        end
                    end

                    POST: begin
                        if (fall_ev) begin
                            if (rd_r) begin
                                sda_o <= rdval[7];
                                tsh   <= {rdval[6:0], 1'b0};
                                bcnt  <= 4'd1;
                                ptr   <= ptr + 8'd1;
                                state <= TX;
                            end else begin
                                sda_o <= 1'b1;
                                bcnt  <= 4'd0;
                                state <= DATA;
                            end
                        end
                    end

                    DATA: begin
                        if (rise_ev) begin
                            sh <= {sh[6:0], sda_f};
                            if (bcnt == 4'd7) begin
                                bcnt <= 4'd0;
                                state <= ACKDRV;
                                if (first_r) begin
                                    ptr     <= {sh[6:0], sda_f};
                                    first_r <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= {sh[6:0], sda_f};
                                        8'd1: reg1_o <= {sh[6:0], sda_f};
                                        8'd2: reg2_o <= {sh[6:0], sda_f};
                                        8'd3: reg3_o <= {sh[6:0], sda_f};
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end else begin
                                bcnt <= bcnt + 4'd1;
                            end
                        end
                    end

                    TX: begin
                        if (fall_ev) begin
                            if (bcnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= TXACK;
                            end else begin
                                sda_o <= tsh[7];
                                tsh   <= {tsh[6:0], 1'b0};
                                bcnt  <= bcnt + 4'd1;
                            end
                        end
                    end

                    TXACK: begin
                        if (rise_ev) begin
                            if (!sda_f) begin
                                state <= POST;
                            end else begin
                                state <= IDLE;
                            end
                        end
                    end

                    default: state <= IDLE;
                endcase
            end
        end
    end

endmodule

// Glitch filter: output follows input only after it has differed
// for 5 consecutive clk cycles (pulses of 4 cycles or fewer are ignored).
module i2c_input_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule
